#!/usr/bin/env bash
# Ad-hoc signs an archived Nectar.app bundle (frameworks, extensions, and main
# executable) with clean App Group entitlements so AltStore and SideStore detect
# `com.apple.security.application-groups` during re-signing and rewrite
# `ALTAppGroups` in Info.plist.
set -euo pipefail

if [ $# -ne 1 ]; then
  echo "Usage: $0 <path/to/Nectar.app>" >&2
  exit 1
fi

APP_PATH="$1"
if [ ! -d "$APP_PATH" ]; then
  echo "App bundle not found: $APP_PATH" >&2
  exit 1
fi

TMP_ENTITLEMENTS="$(mktemp "${TMPDIR:-/tmp}/nectar-adhoc-entitlements.XXXXXX.plist")"
trap 'rm -f "$TMP_ENTITLEMENTS"' EXIT

cat > "$TMP_ENTITLEMENTS" << 'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>com.apple.security.application-groups</key>
	<array>
		<string>group.com.kyrielie.nectar</string>
	</array>
</dict>
</plist>
PLIST

# 1. Sign nested frameworks and dylibs first (bottom-up).
if [ -d "$APP_PATH/Frameworks" ]; then
  find "$APP_PATH/Frameworks" -maxdepth 1 \( -name "*.framework" -o -name "*.dylib" \) -print0 | while IFS= read -r -d '' item; do
    codesign --force --sign - "$item"
  done
fi

# 2. Sign embedded app extensions (widgets need the App Group entitlement).
if [ -d "$APP_PATH/PlugIns" ]; then
  for appex in "$APP_PATH/PlugIns"/*.appex; do
    [ -d "$appex" ] || continue
    case "$(basename "$appex")" in
      *Widget*.appex)
        codesign --force --sign - --entitlements "$TMP_ENTITLEMENTS" "$appex"
        ;;
      *)
        codesign --force --sign - "$appex"
        ;;
    esac
  done
fi

# 3. Sign the host app with the App Group entitlement.
codesign --force --sign - --entitlements "$TMP_ENTITLEMENTS" "$APP_PATH"

# 4. Verify entitlements were embedded so sideloaders can provision the App Group.
verify_entitlement() {
  local target="$1"
  if ! codesign -d --entitlements :- "$target" 2>/dev/null | grep -q "group.com.kyrielie.nectar"; then
    echo "ERROR: Missing group.com.kyrielie.nectar entitlement on $target" >&2
    exit 1
  fi
}

verify_entitlement "$APP_PATH"
if [ -d "$APP_PATH/PlugIns/NectarWidgets.appex" ]; then
  verify_entitlement "$APP_PATH/PlugIns/NectarWidgets.appex"
fi
