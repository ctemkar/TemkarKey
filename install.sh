#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_SRC="$ROOT_DIR/build/AIKeyboard.app"
DEST_DIR="$HOME/Library/Input Methods"
DEST_APP="$DEST_DIR/AIKeyboard.app"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

if [[ "${SKIP_BUILD:-}" != "1" ]]; then # always rebuild: a stale build/ must never reinstall an old binary
  echo "AIKeyboard.app not found; building first..."
  "$ROOT_DIR/build.sh"
fi

mkdir -p "$DEST_DIR"
# Fast incremental sync so the 105 MB GGUF model isn't re-copied on every build
pkill -9 -f "AIKeyboard.app/Contents/MacOS/AIKeyboard" 2>/dev/null || true; sleep 1; rsync -a --delete "$APP_SRC/" "$DEST_APP/"
xattr -dr com.apple.quarantine "$DEST_APP" 2>/dev/null || true
pkill -9 -f "AIKeyboard.app/Contents/MacOS/AIKeyboard" 2>/dev/null || true
killall TextInputMenuAgent 2>/dev/null || true
killall TextInputSwitcher 2>/dev/null || true

# Only run slow LaunchServices + Carbon registration on first install or if --register is passed
if [[ "${1:-}" == "--register" ]] || ! defaults read com.apple.HIToolbox AppleEnabledInputSources 2>/dev/null | grep -q "com.local.inputmethod.AIKeyboard"; then
  if [[ -x "$LSREGISTER" ]]; then
    "$LSREGISTER" -f "$DEST_APP"
  fi

  swift -e "
  import Carbon
  let url = URL(fileURLWithPath: \"$DEST_APP\") as CFURL
  _ = TISRegisterInputSource(url)
  let filter = [kTISPropertyBundleID as String: \"com.local.inputmethod.AIKeyboard\"] as CFDictionary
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
bundle_id = "com.local.inputmethod.AIKeyboard"
mode_id = "com.local.inputmethod.AIKeyboard.en"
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

mkdir -p "$HOME/Library/Application Support/AIKeyboard"
if [[ ! -f "$HOME/Library/Application Support/AIKeyboard/context.txt" ]]; then
  echo "Location: Da Nang, Vietnam" > "$HOME/Library/Application Support/AIKeyboard/context.txt"
fi

echo "Updated $DEST_APP (fast sync complete)."
echo "For context-aware replies: launch TemkarKey, accept its Accessibility prompt, then enable TemkarKey/AIKeyboard in System Settings > Privacy & Security > Accessibility. If needed, choose Grant Accessibility Access… from the TemkarKey menu to prompt again; restart or re-select the input method after granting access."


# Restart the input method and verify the NEW version is the one running.
EXPECTED_VERSION="$(tr -d ' \n' < "$ROOT_DIR/VERSION")"
INSTALLED_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$DEST_APP/Contents/Info.plist" 2>/dev/null || echo unknown)"
echo "TemkarKey version: expected=$EXPECTED_VERSION installed=$INSTALLED_VERSION"
if [[ "$INSTALLED_VERSION" != "$EXPECTED_VERSION" ]]; then
  echo "ERROR: installed bundle is v$INSTALLED_VERSION, expected v$EXPECTED_VERSION. Re-run: rm -rf build && ./install.sh" >&2
  exit 1
fi
open "$DEST_APP" 2>/dev/null || true
for _ in 1 2 3 4 5 6 7 8 9 10; do
  if pgrep -f "AIKeyboard.app/Contents/MacOS/AIKeyboard" >/dev/null; then break; fi
  sleep 1
done
if pgrep -f "AIKeyboard.app/Contents/MacOS/AIKeyboard" >/dev/null; then
  echo "Verified: AIKeyboard v$INSTALLED_VERSION process is running (pid $(pgrep -f 'AIKeyboard.app/Contents/MacOS/AIKeyboard' | head -1))."
else
  echo "ERROR: AIKeyboard v$INSTALLED_VERSION installed but its process is not running." >&2
  echo "Exact restart steps: 1) menu bar input menu -> select another input source, 2) select TemkarKey/AIKeyboard again, 3) click in a text field and type one letter, 4) check: pgrep -fl AIKeyboard and tail -5 ~/Library/Application\\ Support/AIKeyboard/panel-diagnostic.log" >&2
  exit 1
fi

# v1.64: a background input-method process cannot reliably surface the
# Accessibility prompt, so open the pane for the user and print exact steps.
echo ""
echo "ACTION REQUIRED - grant Accessibility so TemkarKey can read chat context for replies:"
echo "  1. System Settings > Privacy & Security > Accessibility is opening now."
echo "  2. Find TemkarKey / AIKeyboard in the list and turn its toggle ON."
echo "     If it is not listed, click + and add: $DEST_APP"
echo "  3. If asked, enter your Mac password to allow the change."
echo "  4. Click in a text field, select TemkarKey, and type one letter."
echo "  5. Verify: tail -5 ~/Library/Application\ Support/TemkarKey/panel-diagnostic.log"
echo "     Look for accessibilityTrust ... trustedAfter=true (or windowCapture ok)."
echo "  Typing works without this grant; only reply context is blind until granted."
open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility" 2>/dev/null || true
