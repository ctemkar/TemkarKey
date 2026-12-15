#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_SRC="$ROOT_DIR/build/AIKeyboard.app"
DEST_DIR="$HOME/Library/Input Methods"
DEST_APP="$DEST_DIR/AIKeyboard.app"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

if [[ ! -d "$APP_SRC" ]]; then
  echo "AIKeyboard.app not found; building first..."
  "$ROOT_DIR/build.sh"
fi

mkdir -p "$DEST_DIR"
# Fast incremental sync so the 105 MB GGUF model isn't re-copied on every build
rsync -a --delete "$APP_SRC/" "$DEST_APP/"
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
