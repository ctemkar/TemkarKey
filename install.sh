#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_SRC="$ROOT_DIR/build/TemkarKeys.app"
DEST_DIR="$HOME/Library/Input Methods"
DEST_APP="$DEST_DIR/TemkarKeys.app"
LEGACY_APP="$DEST_DIR/AIKeyboard.app"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

if [[ "${SKIP_BUILD:-}" != "1" ]]; then # always rebuild: a stale build/ must never reinstall an old binary
  echo "Building TemkarKeys.app..."
  "$ROOT_DIR/build.sh"
fi

MIGRATING=0
if [[ -e "$LEGACY_APP" ]]; then MIGRATING=1; fi
pkill -9 -f "(AIKeyboard|TemkarKeys).app/Contents/MacOS/AIKeyboard" 2>/dev/null || true
sleep 1
bash "$ROOT_DIR/install_bundle.sh" "$APP_SRC" "$DEST_DIR"
xattr -dr com.apple.quarantine "$DEST_APP" 2>/dev/null || true
pkill -9 -f "TemkarKeys.app/Contents/MacOS/AIKeyboard" 2>/dev/null || true
killall TextInputMenuAgent 2>/dev/null || true
killall TextInputSwitcher 2>/dev/null || true

# Only run slow LaunchServices + Carbon registration on first install or if --register is passed
if [[ "${1:-}" == "--register" || "$MIGRATING" == "1" ]] || ! defaults read com.apple.HIToolbox AppleEnabledInputSources 2>/dev/null | grep -q "com.local.inputmethod.TemkarKeys"; then
  if [[ -x "$LSREGISTER" ]]; then
    "$LSREGISTER" -f "$DEST_APP"
  fi

  swift -e "
  import Carbon
  let url = URL(fileURLWithPath: \"$DEST_APP\") as CFURL
  _ = TISRegisterInputSource(url)
  let filter = [kTISPropertyBundleID as String: \"com.local.inputmethod.TemkarKeys\"] as CFDictionary
  if let list = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource] {
      for src in list { _ = TISEnableInputSource(src) }
  }
  "

  python3 - <<'PY'
import os, plistlib, subprocess
plist_path = os.path.expanduser("~/Library/Preferences/com.apple.HIToolbox.plist")
data = {}
if os.path.exists(plist_path):
    with open(plist_path, "rb") as f:
        data = plistlib.load(f)
enabled = data.get("AppleEnabledInputSources", [])
bundle_id = "com.local.inputmethod.TemkarKeys"
mode_id = "com.local.inputmethod.TemkarKeys.en"
changed = False
if not any(e.get("Bundle ID") == bundle_id and e.get("InputSourceKind") == "Keyboard Input Method" for e in enabled if isinstance(e, dict)):
    enabled.append({"Bundle ID": bundle_id, "InputSourceKind": "Keyboard Input Method"})
    changed = True
if not any(e.get("Bundle ID") == bundle_id and e.get("Input Mode") == mode_id for e in enabled if isinstance(e, dict)):
    enabled.append({"Bundle ID": bundle_id, "Input Mode": mode_id, "InputSourceKind": "Input Mode"})
    changed = True
if changed:
    data["AppleEnabledInputSources"] = enabled
    with open(plist_path, "wb") as f:
        plistlib.dump(data, f, fmt=plistlib.FMT_BINARY)
    subprocess.run(["killall", "cfprefsd"], check=False)
PY
  killall TextInputMenuAgent 2>/dev/null || true
  killall TextInputSwitcher 2>/dev/null || true
fi

mkdir -p "$HOME/Library/Application Support/TemkarKeys"
if [[ ! -f "$HOME/Library/Application Support/TemkarKeys/context.txt" ]]; then
  echo "Location: Da Nang, Vietnam" > "$HOME/Library/Application Support/TemkarKeys/context.txt"
fi

echo "Updated $DEST_APP (fast sync complete)."
echo "For context-aware replies, enable TemkarKeys in System Settings > Privacy & Security > Accessibility. Choose Grant Accessibility Access… from the TemkarKeys menu if needed."


# Restart the input method and verify the NEW version is the one running.
EXPECTED_VERSION="$(tr -d ' \n' < "$ROOT_DIR/VERSION")"
INSTALLED_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$DEST_APP/Contents/Info.plist" 2>/dev/null || echo unknown)"
echo "TemkarKeys version: expected=$EXPECTED_VERSION installed=$INSTALLED_VERSION"
if [[ "$INSTALLED_VERSION" != "$EXPECTED_VERSION" ]]; then
  echo "ERROR: installed bundle is v$INSTALLED_VERSION, expected v$EXPECTED_VERSION. Re-run: rm -rf build && ./install.sh" >&2
  exit 1
fi
open "$DEST_APP" 2>/dev/null || true
for _ in 1 2 3 4 5 6 7 8 9 10; do
  if pgrep -f "TemkarKeys.app/Contents/MacOS/AIKeyboard" >/dev/null; then break; fi
  sleep 1
done
if pgrep -f "TemkarKeys.app/Contents/MacOS/AIKeyboard" >/dev/null; then
  echo "Verified: TemkarKeys v$INSTALLED_VERSION process is running (pid $(pgrep -f 'TemkarKeys.app/Contents/MacOS/AIKeyboard' | head -1))."
else
  echo "ERROR: TemkarKeys v$INSTALLED_VERSION installed but its process is not running." >&2
  echo "Select another input source, then select TemkarKeys and type in a text field." >&2
  exit 1
fi

# v1.64: a background input-method process cannot reliably surface the
# Accessibility prompt, so open the pane for the user and print exact steps.
echo ""
echo "ACTION REQUIRED - grant Accessibility so TemkarKeys can read chat context for replies:"
echo "  1. System Settings > Privacy & Security > Accessibility is opening now."
echo "  2. Find TemkarKeys in the list and turn its toggle ON."
echo "     If it is not listed, click + and add: $DEST_APP"
echo "  3. If asked, enter your Mac password to allow the change."
echo "  4. Click in a text field, select TemkarKeys, and type one letter."
echo "  5. Verify: tail -5 ~/Library/Application\ Support/TemkarKeys/panel-diagnostic.log"
echo "     Look for accessibilityTrust ... trustedAfter=true (or windowCapture ok)."
echo "  Typing works without this grant; only reply context is blind until granted."
open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility" 2>/dev/null || true
