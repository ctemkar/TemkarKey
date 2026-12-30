#!/bin/bash
# Simulator-only UI test of the real TemkarKeys keyboard extension.
# Needs Xcode and Deps/ (bash iOS/fetch_deps.sh --ios-only). NOT a device test.
# Output: build/ios-ui/KeyboardBar.xcresult and build/ios-ui/screenshots/
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="$PWD/build/ios-ui"
rm -rf "$OUT"; mkdir -p "$OUT/screenshots"

NAME="TemkarKeys-UITest"
TYPE=$(xcrun simctl list devicetypes | sed -n 's/^iPhone 1[5-9] (\(.*\))$/\1/p' | tail -1)
RUNTIME=$(xcrun simctl list runtimes | awk '/^iOS/ {print $NF}' | tail -1)
UDID=$(xcrun simctl create "$NAME" "$TYPE" "$RUNTIME")
trap 'xcrun simctl shutdown "$UDID" >/dev/null 2>&1 || true; xcrun simctl delete "$UDID" || true' EXIT
echo "Simulator: $TYPE $RUNTIME $UDID"

ARGS=(-project iOS/AIKeyboardiOS.xcodeproj -scheme UT -destination "id=$UDID" -derivedDataPath "$OUT/dd")
xcrun simctl boot "$UDID"
xcrun simctl bootstatus "$UDID" -b
xcodebuild "${ARGS[@]}" build-for-testing -quiet
xcrun simctl install "$UDID" "$OUT/dd/Build/Products/Debug-iphonesimulator/AIKeyboardiOS.app"

# Enable the extension as the first keyboard, then reboot so it is picked up.
xcrun simctl spawn "$UDID" defaults write -g AppleKeyboards -array \
  "com.local.inputmethod.TemkarKeysiOS.Keyboard" "en_US@sw=QWERTY;hw=Automatic"
xcrun simctl spawn "$UDID" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true
defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool false
xcrun simctl shutdown "$UDID"
xcrun simctl boot "$UDID"
xcrun simctl bootstatus "$UDID" -b

status=0
xcodebuild "${ARGS[@]}" test-without-building \
  -only-testing:AIKeyboardUITests/KeyboardBarTests \
  -resultBundlePath "$OUT/KeyboardBar.xcresult" || status=$?
xcrun xcresulttool export attachments --path "$OUT/KeyboardBar.xcresult" --output-path "$OUT/screenshots" || true
exit "$status"
