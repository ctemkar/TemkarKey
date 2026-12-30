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

TYPE=$(xcrun simctl list devicetypes | sed -n '/^iPhone 1[5-9] /{ /unavailable/! s/^iPhone [^(]* (\([^)]*\)).*$/\1/p; }' | tail -1)
if [ -z "$TYPE" ]; then
  TYPE=$(xcrun simctl list devicetypes | sed -n '/^iPhone /{ /unavailable/! s/^iPhone [^(]* (\([^)]*\)).*$/\1/p; }' | tail -1)
fi
RUNTIME=$(xcrun simctl list runtimes | awk '/^iOS / && !/unavailable/ {print $NF}' | tail -1)
if [ -z "$TYPE" ] || [ -z "$RUNTIME" ]; then
  echo "ERROR: no available iPhone simulator device type or iOS runtime in the selected Xcode" >&2
  exit 1
fi

eval "$(xcrun simctl list runtimes --json | python3 -c 'import json,sys; rs=[r for r in json.load(sys.stdin)["runtimes"] if r.get("isAvailable") and "iOS" in r["identifier"] and any(t["name"].startswith("iPhone") and "Duo" not in t["name"] and t["name"][7:8].isdigit() for t in r["supportedDeviceTypes"])]; rs.sort(key=lambda r:[int(x) for x in r["version"].split(".")]); r=rs[-1]; ts=[t for t in r["supportedDeviceTypes"] if t["name"].startswith("iPhone") and "mini" not in t["name"] and "Duo" not in t["name"] and t["name"][7:8].isdigit() and "SE" not in t["name"]]; print("TYPE="+ts[0]["identifier"]); print("RUNTIME="+r["identifier"])')"; echo "Selected compatible simulator: $TYPE $RUNTIME"; NAME="TemkarKeys-UITest-${GITHUB_RUN_ID:-local}-${GITHUB_RUN_ATTEMPT:-0}-$$"
NAME="TemkarKeys-UITest-${GITHUB_RUN_ID:-local}-${GITHUB_RUN_ATTEMPT:-0}-$$"; UDID=""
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
  if [ -n "$UDID" ]; then
    xcrun simctl shutdown "$UDID" >/dev/null 2>&1 || true
    xcrun simctl delete "$UDID" >/dev/null 2>&1 || true
  fi
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP
UDID=$(xcrun simctl create "$NAME" "$TYPE" "$RUNTIME")
echo "Simulator: $TYPE $RUNTIME $UDID"

ARGS=(-project iOS/AIKeyboardiOS.xcodeproj -scheme UT -destination "id=$UDID" -derivedDataPath "$OUT/dd" SWIFT_TREAT_WARNINGS_AS_ERRORS=NO GCC_TREAT_WARNINGS_AS_ERRORS=NO OTHER_SWIFT_FLAGS=-suppress-warnings)
xcrun simctl boot "$UDID"
xcrun simctl bootstatus "$UDID" -b
xcodebuild "${ARGS[@]}" build-for-testing -quiet
xcrun simctl install "$UDID" "$OUT/dd/Build/Products/Debug-iphonesimulator/AIKeyboardiOS.app"

# The UI test enables the installed extension in simulator Settings.
xcrun simctl spawn "$UDID" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true; xcrun simctl spawn "$UDID" defaults write com.apple.keyboard.preferences AppleKeyboards -array "en_US@sw=QWERTY;hw=Automatic" "com.ctemkar.temkarkeys.keyboard"
defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool false

status=0
xcodebuild "${ARGS[@]}" test-without-building \
  -only-testing:AIKeyboardUITests/KeyboardBarTests \
  -resultBundlePath "$OUT/KeyboardBar.xcresult" || status=$?
xcrun xcresulttool export attachments --path "$OUT/KeyboardBar.xcresult" --output-path "$OUT/screenshots" || true
exit "$status"
