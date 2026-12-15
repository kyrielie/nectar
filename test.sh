#!/usr/bin/env bash
# ==============================================================================
# test.sh — Run Nectar's test suite and SwiftLint locally
#
# Mirrors the local testing workflow used across the suite (same as Ambrosia).
#
# Usage:
#   ./test.sh                     Run SwiftLint + JS tests + unit test suite (Nectar-CI)
#   ./test.sh --no-lint           Skip SwiftLint, run JS and unit tests only
#   ./test.sh --lint-only         Run SwiftLint only, skip tests
#   ./test.sh --no-js             Skip JS unit tests (Tests/JS)
#   ./test.sh --js-only           Run JS unit tests (Tests/JS) only
#   ./test.sh --filter PATTERN    Run only tests matching PATTERN
#                                  (e.g. AO3KitTests/AO3LinkTests)
#   ./test.sh -q | --quiet        Suppress verbose output; print pass/fail summary
#                                  and write failures/summary to testresults.txt
#                                  (preferred for agent runs; full logs are saved
#                                  to /tmp/nectar-test-output.log and
#                                  /tmp/nectar-js-test-output.log)
#   ./test.sh performance         Run XCTest measure tests (Nectar-Performance plan)
#   ./test.sh screenshots         Run screenshot UI tests (resets app container first)
#   ./test.sh screenshots-debug   Run screenshot UI tests with full log and result bundle
#   ./test.sh -h | --help         Show this message
# ==============================================================================

set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

PROJECT="NetNewsWire.xcodeproj"
SCHEME="Nectar-iOS"
DESTINATION="platform=iOS Simulator,name=iPhone 17"
XCCONFIG=".github/ios-ci-no-signing.xcconfig"
TEST_PLAN="Nectar-CI"

RUN_LINT=1
RUN_JS_TESTS=1
RUN_TESTS=1
RUN_THEME_SUITES=0
JS_ONLY=0
QUIET=0
FILTER=""
MODE="ci"

# Default skipped theme suites during standard test runs (see docs/release-pipeline.md)
THEME_SKIP_ARGS=(
  -skip-testing:Nectar-iOSTests/ArticleThemeCheckMatrixTests
  -skip-testing:Nectar-iOSTests/ArticleThemeSmokeTests
  -skip-testing:Nectar-iOSTests/ArticleThemeRenderDiffTests
  -skip-testing:Nectar-iOSTests/ArticleThemeColorProbeTests
  -skip-testing:Nectar-iOSTests/ThemeColorTableGuardTests
)

# Reset app container for UI tests
reset_app_container() {
  xcrun simctl uninstall booted com.kyrielie.nectar >/dev/null 2>&1 || true
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --no-lint)
      RUN_LINT=0
      shift
      ;;
    --lint-only)
      RUN_JS_TESTS=0
      RUN_TESTS=0
      shift
      ;;
    --no-js)
      RUN_JS_TESTS=0
      shift
      ;;
    --js-only)
      JS_ONLY=1
      RUN_LINT=0
      RUN_JS_TESTS=1
      RUN_TESTS=0
      shift
      ;;
    --filter)
      FILTER="${2:?--filter requires a PATTERN argument}"
      shift 2
      ;;
    --with-theme-suites)
      RUN_THEME_SUITES=1
      shift
      ;;
    -q|--quiet)
      QUIET=1
      shift
      ;;
    performance)
      MODE="performance"
      TEST_PLAN="Nectar-Performance"
      RUN_JS_TESTS=0
      shift
      ;;
    screenshots)
      MODE="screenshots"
      RUN_LINT=0
      RUN_JS_TESTS=0
      shift
      ;;
    screenshots-debug)
      MODE="screenshots-debug"
      RUN_LINT=0
      RUN_JS_TESTS=0
      shift
      ;;
    -h|--help)
      sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      echo "Run './test.sh --help' for usage." >&2
      exit 1
      ;;
  esac
done

# Skip JS tests when filtering to a specific XCTest identifier unless --js-only was requested
if [[ -n "$FILTER" && "$JS_ONLY" -eq 0 ]]; then
  RUN_JS_TESTS=0
fi

status=0
results_file="$(pwd)/testresults.txt"
{
  echo "Nectar test run: $(date -u +"%Y-%m-%dT%H:%M:%SZ")"
  echo "Command: $0 $*"
  echo ""
} > "$results_file"

# Step 1: SwiftLint
if [[ "$RUN_LINT" -eq 1 ]]; then
  if command -v swiftlint >/dev/null 2>&1; then
    echo "==> Running SwiftLint (swiftlint lint --strict)"
    echo "=== SwiftLint ===" >> "$results_file"
    set +e
    swiftlint lint --strict >> "$results_file"
    lint_status=$?
    set -e
    if [[ "$lint_status" -ne 0 ]]; then
      echo "==> SwiftLint failed" >&2
      status=1
    else
      echo "==> SwiftLint passed"
      echo "SwiftLint passed" >> "$results_file"
    fi
    echo "" >> "$results_file"
  else
    echo "==> SwiftLint not installed, skipping (install with: brew install swiftlint)" >&2
  fi
fi

# Step 2: JS unit tests (Tests/JS)
if [[ "$RUN_JS_TESTS" -eq 1 ]]; then
  if ! command -v npm >/dev/null 2>&1; then
    echo "==> npm not installed, cannot run Tests/JS (install Node.js or pass --no-js)" >&2
    status=1
  elif [[ ! -d "Tests/JS/node_modules" ]]; then
    echo "==> Tests/JS/node_modules missing; run 'npm --prefix Tests/JS ci' first (or pass --no-js)" >&2
    status=1
  else
    echo "==> Running JS tests (Tests/JS)..."
    set +e
    if [[ "$QUIET" -eq 1 ]]; then
      npm --prefix Tests/JS test >/tmp/nectar-js-test-output.log 2>&1
      js_status=$?
    else
      npm --prefix Tests/JS test 2>&1 | tee /tmp/nectar-js-test-output.log
      js_status=${PIPESTATUS[0]}
    fi
    set -e

    if [[ "$js_status" -ne 0 ]]; then
      status=1
      echo "==> JS tests failed (exit $js_status)" >&2
      if [[ "$QUIET" -eq 1 ]]; then
        echo "    Full output: /tmp/nectar-js-test-output.log" >&2
      fi
      {
        echo "=== JS Tests ==="
        tail -n 80 /tmp/nectar-js-test-output.log || true
        echo ""
      } >> "$results_file"
    else
      echo "==> JS tests passed"
    fi
  fi
fi

# Step 3: Xcode tests
if [[ "$RUN_TESTS" -eq 1 ]]; then
  if [[ "$MODE" == "screenshots" ]]; then
    echo "==> Running screenshot UI tests (resetting container first)..."
    reset_app_container
    xcodebuild_args=(
      -project "$PROJECT"
      -scheme "Nectar-iOSUITests"
      -only-testing:Nectar-iOSUITests/NectarUITests/testTakeScreenshots
      -xcconfig "$XCCONFIG"
      -destination "$DESTINATION"
      test
    )
  elif [[ "$MODE" == "screenshots-debug" ]]; then
    echo "==> Running screenshot UI tests with debug log..."
    reset_app_container
    mkdir -p build
    rm -rf build/ui-test.xcresult
    set +e
    xcodebuild -project "$PROJECT" \
      -scheme "Nectar-iOSUITests" \
      -only-testing:Nectar-iOSUITests/NectarUITests/testTakeScreenshots \
      -xcconfig "$XCCONFIG" \
      -destination "$DESTINATION" \
      -resultBundlePath build/ui-test.xcresult \
      test > build/ui-test.log 2>&1
    test_status=$?
    tail -n 40 build/ui-test.log
    echo
    echo "--- [NectarUITest] lines ---"
    grep '\[NectarUITest\]' build/ui-test.log || true
    exit "$test_status"
  else
    echo "==> Running tests ($TEST_PLAN on $DESTINATION)..."
    derived_data_dir="$(pwd)/DerivedData/Tests"
    result_bundle="${derived_data_dir}/Nectar-latest.xcresult"
    log_file="/tmp/nectar-test-output.log"
    mkdir -p "$derived_data_dir"
    rm -rf "$result_bundle"

    xcodebuild_args=(
      -project "$PROJECT"
      -scheme "$SCHEME"
      -testPlan "$TEST_PLAN"
      -xcconfig "$XCCONFIG"
      -destination "$DESTINATION"
      -resultBundlePath "$result_bundle"
      test
    )
    if [[ -n "$FILTER" ]]; then
      xcodebuild_args=(-only-testing:"$FILTER" "${xcodebuild_args[@]}")
    elif [[ "$RUN_THEME_SUITES" -eq 0 && "$MODE" == "ci" ]]; then
      xcodebuild_args=("${THEME_SKIP_ARGS[@]}" "${xcodebuild_args[@]}")
    fi
  fi

  set +e
  if [[ "$QUIET" -eq 1 ]]; then
    xcodebuild "${xcodebuild_args[@]}" >"$log_file" 2>&1
    test_status=$?
  elif command -v xcbeautify >/dev/null 2>&1; then
    xcodebuild "${xcodebuild_args[@]}" 2>&1 | tee "$log_file" | xcbeautify
    test_status=${PIPESTATUS[0]}
  else
    xcodebuild "${xcodebuild_args[@]}" 2>&1 | tee "$log_file"
    test_status=${PIPESTATUS[0]}
  fi
  set -e

  if [[ "$test_status" -ne 0 ]]; then
    status=1
    echo "==> Tests failed (exit $test_status)" >&2
    if [[ "$QUIET" -eq 1 ]]; then
      echo "    Full output: $log_file" >&2
    fi
  else
    echo "==> Tests passed"
  fi

  {
    echo "=== Xcode Tests ($TEST_PLAN) ==="
    if [[ "$test_status" -ne 0 && -f "$log_file" ]]; then
      grep -E "error:|Test Case .* failed" "$log_file" | head -n 80 || true
    fi
    if [[ -n "${result_bundle:-}" && -d "$result_bundle" ]]; then
      xcrun xcresulttool get test-results summary --path "$result_bundle" 2>&1 || true
    fi
    echo ""
  } >> "$results_file"
fi

echo "==> Results written to $results_file"

if [[ "$status" -eq 0 ]]; then
  echo "==> All checks passed"
else
  echo "==> One or more checks failed" >&2
fi

exit "$status"
