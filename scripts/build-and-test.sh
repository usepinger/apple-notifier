#!/usr/bin/env bash
# Builds and tests every target. Run from anywhere: scripts/build-and-test.sh
#
#   1. xcodegen generate
#   2. swift test in Packages/PingerNotifierCore (PingerNotifierCore + PingerNotifierUI, on macOS)
#   3. Build the shared package for iOS, watchOS, tvOS, and macOS
#   4. For each app target in project.yml: build, then run its tests
#
# App targets that aren't in project.yml yet (still commented out) are skipped.
# Options (env vars):
#   IOS_SIMULATOR="iPhone 17"            Simulator used for iOS tests
#   WATCHOS_SIMULATOR="Apple Watch Series 11 (46mm)"
#   TVOS_SIMULATOR="Apple TV 4K (3rd generation)"
#   SKIP_TESTS=1                          Build only
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

IOS_SIMULATOR="${IOS_SIMULATOR:-iPhone 17}"
WATCHOS_SIMULATOR="${WATCHOS_SIMULATOR:-Apple Watch Series 11 (46mm)}"
TVOS_SIMULATOR="${TVOS_SIMULATOR:-Apple TV 4K (3rd generation)}"
SKIP_TESTS="${SKIP_TESTS:-0}"
XCB=(xcodebuild -quiet CODE_SIGNING_ALLOWED=NO)

step() { printf '\n==> %s\n' "$*"; }

step "xcodegen generate"
xcodegen generate

step "swift test (PingerNotifierCore package)"
if [[ "$SKIP_TESTS" == 1 ]]; then
  (cd Packages/PingerNotifierCore && swift build)
else
  (cd Packages/PingerNotifierCore && swift test)
fi

for platform in "iOS Simulator" "watchOS Simulator" "tvOS Simulator" "macOS"; do
  step "Build shared package for $platform"
  (cd Packages/PingerNotifierCore && "${XCB[@]}" -scheme PingerNotifierCore-Package \
    -destination "generic/platform=$platform" build)
done

# scheme | generic build destination | test destination
TARGETS=(
  "UsePingeriOS|generic/platform=iOS Simulator|platform=iOS Simulator,name=$IOS_SIMULATOR"
  "UsePingerWatchOS|generic/platform=watchOS Simulator|platform=watchOS Simulator,name=$WATCHOS_SIMULATOR"
  "UsePingerTVOS|generic/platform=tvOS Simulator|platform=tvOS Simulator,name=$TVOS_SIMULATOR"
  "UsePingerMacOS|generic/platform=macOS|platform=macOS,arch=$(uname -m)"
)

for entry in "${TARGETS[@]}"; do
  IFS='|' read -r scheme build_dest test_dest <<<"$entry"
  if ! grep -qE "^  $scheme:" project.yml; then
    step "Skip $scheme (not enabled in project.yml)"
    continue
  fi
  step "Build $scheme ($build_dest)"
  "${XCB[@]}" -project UsePinger.xcodeproj -scheme "$scheme" -destination "$build_dest" build
  if [[ "$SKIP_TESTS" != 1 ]]; then
    step "Test $scheme ($test_dest)"
    "${XCB[@]}" -project UsePinger.xcodeproj -scheme "$scheme" -destination "$test_dest" test
  fi
done

step "All builds and tests passed"
