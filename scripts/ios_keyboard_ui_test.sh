#!/bin/bash
# Simulator-only UI test of the real TemkarKeys keyboard extension.
# Needs Xcode and Deps/ (bash iOS/fetch_deps.sh --ios-only). NOT a device test.
# Output: build/ios-ui/KeyboardBar.xcresult and build/ios-ui/screenshots/
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="$PWD/build/ios-ui"
rm -rf "$OUT"; mkdir -p "$OUT/screenshots"

command -v xcodebuild >/dev/null || { echo "ERROR: xcodebuild is unavailable" >&2; exit 1; }
command -v xcrun >/dev/null || { echo "ERROR: xcrun is unavailable" >&2; exit 1; }
xcodebuild -version

# Pick an existing available iPhone simulator: its device type and runtime
# are already a compatible pair. Picking newest type and newest runtime
# separately can pair incompatible ones ("Incompatible device").
UDID=$(xcrun simctl list devices available -j | python3 -c '
import json,sys
d=json.load(sys.stdin)
for runtime,devs in d.get("devices",{}).items():
    if "iOS" not in runtime: continue
    for dev in devs:
        if dev.get("isAvailable") and dev.get("name","").startswith("iPhone"):
            print(dev["udid"]); raise SystemExit
')
if [ -z "$UDID" ]; then
  echo "ERROR: no available iPhone simulator in the selected Xcode" >&2
  exit 1
fi
echo "Simulator: $UDID"

HARDWARE_KEYBOARD_WAS_SET=false
HARDWARE_KEYBOARD_VALUE=""
if defaults read com.apple.iphonesimulator ConnectHardwareKeyboard >/dev/null 2>&1; then
  HARDWARE_KEYBOARD_WAS_SET=true
  HARDWARE_KEYBOARD_VALUE=$(defaults read com.apple.iphonesimulator ConnectHardwareKeyboard)
fi
cleanup() {
  local status=$?
  trap - EXIT
  if [ "$HARDWARE_KEYBOARD_WAS_SET" = true ]; then
    defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool "$HARDWARE_KEYBOARD_VALUE" || true
  else
    defaults delete com.apple.iphonesimulator ConnectHardwareKeyboard >/dev/null 2>&1 || true
  fi
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

ARGS=(-project iOS/AIKeyboardiOS.xcodeproj -scheme UT -destination "id=$UDID" -derivedDataPath "$OUT/dd")
xcrun simctl boot "$UDID" || true
xcrun simctl bootstatus "$UDID" -b
xcodebuild "${ARGS[@]}" build-for-testing -quiet
xcrun simctl install "$UDID" "$OUT/dd/Build/Products/Debug-iphonesimulator/AIKeyboardiOS.app"

# The UI test enables the installed extension in simulator Settings.
xcrun simctl spawn "$UDID" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true
defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool false

status=0
xcodebuild "${ARGS[@]}" test-without-building \
  -only-testing:AIKeyboardUITests/KeyboardBarTests \
  -resultBundlePath "$OUT/KeyboardBar.xcresult" || status=$?
xcrun xcresulttool export attachments --path "$OUT/KeyboardBar.xcresult" --output-path "$OUT/screenshots" || true
exit "$status"
