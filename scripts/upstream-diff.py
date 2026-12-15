#!/usr/bin/env python3
"""Compare Nectar against an upstream NetNewsWire checkout or Repomix XML.

Usage:
  python3 scripts/upstream-diff.py --upstream ../NetNewsWire
  python3 scripts/upstream-diff.py --upstream ../NetNewsWire --tracked-only
  python3 scripts/upstream-diff.py --upstream ../NetNewsWire --json
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

NOISE_DIRS = {
    ".git",
    ".build",
    ".swiftpm",
    ".claude",
    "DerivedData",
    "build",
    "dist",
    "plans",
    "__pycache__",
}

NOISE_FILES = {
    ".DS_Store",
    "Package.resolved",
    "testresults.txt",
}

NOISE_EXTENSIONS = {".xcuserstate", ".xcuserdatad"}

OUT_OF_SCOPE_PREFIXES = (
    "Mac/",
    "Widget/",
    "NetNewsWire.xcodeproj/",
    "AppStore/",
    "Appcasts/",
    "AppleScript/",
    "Intents/",
    "Modules/CloudKitSync/",
    "Modules/NewsBlur/",
    "Modules/Secrets/",
    "Modules/SyncDatabase/",
    "Shared/Article Extractor/",
    "Resources/Themes/",
    "iOS/ShareExtension/",
    "Modules/RSCore/Sources/RSCore/AppKit/",
    "Modules/RSCore/Sources/RSCoreObjC/",
    "Modules/RSCore/Sources/RSCoreResources/AppKit/",
    "Modules/RSWeb/Sources/RSWeb/MacWebBrowser.swift",
    "Modules/RSWeb/Tests/RSWebTests/MacWebBrowserTests.swift",
    "Tests/NetNewsWireTests/",
)

NECTAR_OWNED_PREFIXES = (
    "Modules/AO3Kit/",
    "Modules/AnnotationsKit/",
    "Modules/AppChrome/",
    "Modules/ArticleTheming/",
    "Modules/BackupRestore/",
    "Modules/HexColor/",
    "Modules/ReadingStats/",
    "Modules/ReadingTime/",
    "NectarWidgets/",
    "Shared/Widgets/",
    "Themes/",
    "gallery/",
    "landing/",
    "appstore/",
    "fastlane/",
    "docs/",
    "scripts/",
    "demo-feeds/",
)

UPSTREAM_TRACKED_PREFIXES = (
    "Modules/RSWeb/",
    "Modules/RSParser/",
    "Modules/FeedFinder/",
    "Modules/RSCore/",
    "Modules/RSDatabase/",
    "Shared/Article Rendering/",
)

UPSTREAM_TRACKED_EXACT = {
    "iOS/Article/WebViewController.swift",
    "iOS/Article/PreloadedWebView.swift",
    "iOS/SceneCoordinator.swift",
    "Modules/ArticlesDatabase/Sources/ArticlesDatabase/SearchTable.swift",
}

FROZEN_PREFIXES = (
    "Modules/RSTree/",
    "ShareExtension/",
)


def classify_tier(rel_path: str) -> str:
    """Return Ownership Tier for a Nectar relative path."""
    if rel_path in UPSTREAM_TRACKED_EXACT or rel_path.startswith(UPSTREAM_TRACKED_PREFIXES):
        return "Upstream-Tracked"
    if rel_path.startswith("Modules/ArticlesDatabase/"):
        return "Nectar-Owned"
    if rel_path.startswith(NECTAR_OWNED_PREFIXES):
        return "Nectar-Owned"
    if rel_path.startswith(FROZEN_PREFIXES):
        return "Frozen / Quarantined"
    return "Other / Carryover"


def is_noise(rel_path: str) -> bool:
    parts = Path(rel_path).parts
    if any(part in NOISE_DIRS for part in parts):
        return True
    name = parts[-1] if parts else ""
    if name in NOISE_FILES:
        return True
    if any(rel_path.endswith(ext) for ext in NOISE_EXTENSIONS):
        return True
    return False


def is_out_of_scope_upstream(rel_path: str) -> bool:
    return rel_path.startswith(OUT_OF_SCOPE_PREFIXES)


def normalized_digest(raw: bytes) -> str:
    """Hash text with normalized LF and stripped trailing newlines; raw bytes for binary."""
    try:
        text = raw.decode("utf-8")
        normalized = text.replace("\r\n", "\n").rstrip("\n") + "\n"
        return hashlib.sha256(normalized.encode("utf-8")).hexdigest()
    except UnicodeDecodeError:
        return hashlib.sha256(raw).hexdigest()


def collect_dir_files(root: Path) -> dict[str, str]:
    files: dict[str, str] = {}
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = sorted(d for d in dirnames if d not in NOISE_DIRS)
        for filename in sorted(filenames):
            full = Path(dirpath) / filename
            rel = full.relative_to(root).as_posix()
            if is_noise(rel):
                continue
            files[rel] = normalized_digest(full.read_bytes())
    return files


def collect_repomix_files(xml_path: Path) -> dict[str, str]:
    raw_text = xml_path.read_text(encoding="utf-8", errors="replace")
    # Support standard Repomix <file path="...">...</file> blocks.
    try:
        root = ET.fromstring(raw_text)
        files: dict[str, str] = {}
        for elem in root.iter("file"):
            rel = elem.attrib.get("path")
            if not rel or is_noise(rel):
                continue
            body = elem.text or ""
            files[rel] = normalized_digest(body.encode("utf-8"))
        if files:
            return files
    except ET.ParseError:
        pass

    pattern = re.compile(r'<file path="([^"]+)">\n?(.*?)</file>', re.DOTALL)
    files = {}
    for match in pattern.finditer(raw_text):
        rel, body = match.group(1), match.group(2)
        if not is_noise(rel):
            files[rel] = normalized_digest(body.encode("utf-8"))
    return files


def git_info(repo: Path) -> dict[str, str]:
    if not (repo / ".git").exists():
        return {}
    info: dict[str, str] = {}
    for key, args in (
        ("sha", ["git", "-C", str(repo), "rev-parse", "HEAD"]),
        ("describe", ["git", "-C", str(repo), "describe", "--tags", "--always"]),
        ("date", ["git", "-C", str(repo), "log", "-1", "--format=%ci"]),
    ):
        try:
            out = subprocess.check_output(args, text=True, stderr=subprocess.DEVNULL).strip()
            info[key] = out
        except subprocess.CalledProcessError:
            pass
    return info


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--upstream",
        type=Path,
        default=Path(__file__).resolve().parents[2] / "NetNewsWire",
        help="Path to local NetNewsWire checkout or Repomix XML (default: ../NetNewsWire)",
    )
    parser.add_argument(
        "--nectar",
        type=Path,
        default=Path(__file__).resolve().parents[1],
        help="Path to Nectar repository root",
    )
    parser.add_argument(
        "--tracked-only",
        action="store_true",
        help="Only print modified/deleted diffs for Upstream-Tracked paths",
    )
    parser.add_argument(
        "--json",
        action="store_true",
        help="Emit machine-readable JSON summary",
    )
    args = parser.parse_args()

    if not args.upstream.exists():
        print(f"error: upstream path not found: {args.upstream}", file=sys.stderr)
        return 2

    nectar_files = collect_dir_files(args.nectar.resolve())
    if args.upstream.is_file():
        upstream_files = collect_repomix_files(args.upstream.resolve())
        upstream_meta = {"source": str(args.upstream)}
    else:
        upstream_files = collect_dir_files(args.upstream.resolve())
        upstream_meta = git_info(args.upstream.resolve())

    common = sorted(set(nectar_files) & set(upstream_files))
    identical = [p for p in common if nectar_files[p] == upstream_files[p]]
    modified = [p for p in common if nectar_files[p] != upstream_files[p]]
    nectar_only = sorted(set(nectar_files) - set(upstream_files))
    upstream_only_all = sorted(set(upstream_files) - set(nectar_files))
    upstream_out_of_scope = [p for p in upstream_only_all if is_out_of_scope_upstream(p)]
    upstream_deleted = [p for p in upstream_only_all if not is_out_of_scope_upstream(p)]

    tracked_modified = [p for p in modified if classify_tier(p) == "Upstream-Tracked"]
    tracked_identical = [p for p in identical if classify_tier(p) == "Upstream-Tracked"]
    tracked_deleted = [p for p in upstream_deleted if classify_tier(p) == "Upstream-Tracked"]

    payload = {
        "upstream": upstream_meta,
        "counts": {
            "identical": len(identical),
            "modified": len(modified),
            "nectar_only": len(nectar_only),
            "upstream_only_out_of_scope": len(upstream_out_of_scope),
            "upstream_only_deleted": len(upstream_deleted),
            "upstream_tracked_identical": len(tracked_identical),
            "upstream_tracked_modified": len(tracked_modified),
            "upstream_tracked_deleted": len(tracked_deleted),
        },
        "upstream_tracked_modified": tracked_modified,
        "upstream_tracked_deleted": tracked_deleted,
    }

    if args.json:
        print(json.dumps(payload, indent=2))
        return 0

    print("Upstream:", upstream_meta or args.upstream)
    print(f"Identical carryover:        {len(identical)}")
    print(f"Modified from upstream:     {len(modified)}")
    print(f"Nectar-original:            {len(nectar_only)}")
    print(f"Upstream-only (out-of-scope): {len(upstream_out_of_scope)}")
    print(f"Upstream-only (deleted):    {len(upstream_deleted)}")
    print(f"\nUpstream-Tracked summary: {len(tracked_identical)} identical, "
          f"{len(tracked_modified)} modified, {len(tracked_deleted)} upstream-only")

    if args.tracked_only:
        print("\nUpstream-Tracked modified:")
        for p in tracked_modified:
            print(f"  {p}")
        if tracked_deleted:
            print("\nUpstream-Tracked upstream-only:")
            for p in tracked_deleted:
                print(f"  {p}")
    else:
        print("\nModified (by tier):")
        for p in modified:
            print(f"  [{classify_tier(p)}] {p}")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
