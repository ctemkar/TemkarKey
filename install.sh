#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_SRC="$ROOT_DIR/build/TemkarKeys.app"
DEST_DIR="$HOME/Library/Input Methods"
DEST_APP="$DEST_DIR/TemkarKeys.app"
LEGACY_APP="$DEST_DIR/AIKeyboard.app"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

# Always rebuild so a stale build/ copy never gets installed. CI may
# set SKIP_BUILD=1 only when it built in the same step.
if [[ "${SKIP_BUILD:-0}" != "1" ]]; then
  echo "Building TemkarKeys $(cat "$ROOT_DIR/VERSION")..."
  bash "$ROOT_DIR/build.sh"
fi
if [[ ! -d "$APP_SRC" ]]; then
  echo "Build output not found at $APP_SRC. Run ./build.sh first." >&2
  exit 1
fi

MIGRATING=0
[[ -e "$LEGACY_APP" ]] && MIGRATING=1
mkdir -p "$DEST_DIR"
pkill -9 -f "TemkarKeys.app/Contents/MacOS/AIKeyboard" 2>/dev/null || true
pkill -9 -f "AIKeyboard.app/Contents/MacOS/AIKeyboard" 2>/dev/null || true
sleep 1
bash "$ROOT_DIR/install_bundle.sh" "$APP_SRC" "$DEST_DIR"
xattr -dr com.apple.quarantine "$DEST_APP" 2>/dev/null || true

# v1.75: remove EVERY other TemkarKeys.app/AIKeyboard.app copy
# (mdfind + full find + LaunchServices dump: /Library/Input Methods,
# /Applications, ~/Applications, Downloads, build dirs incl. the
# self-hosted runner _work copy, DerivedData, Trash), print the list,
# unregister exact paths, lsregister -kill -r AFTER deletion, re-scan,
# kill cfprefsd/TextInputMenuAgent, fail only if a duplicate survives.
# See cleanup_duplicates.sh for why v1.72-v1.74 cleanup never worked.
bash "$ROOT_DIR/cleanup_duplicates.sh" "$DEST_APP" "$ROOT_DIR"

# ALWAYS register, enable and select (v1.73/v1.75). TIS returns TWO
# sources for one correct install: parent
# com.local.inputmethod.TemkarKeys + mode ...TemkarKeys.en. Count 2
# is CORRECT, not a duplicate: v1.73/v1.74 exited on it before
# launching, so the app never ran (log stopped at v1.71). Picker
# greyed rows are already-enabled entries.
if [[ -x "$LSREGISTER" ]]; then "$LSREGISTER" -f "$DEST_APP" || true; fi
swift -e '
import Carbon
import Foundation
let url = URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL
print("TISRegisterInputSource status: \(TISRegisterInputSource(url))")
let filter = [kTISPropertyBundleID as String: "com.local.inputmethod.TemkarKeys"] as CFDictionary
let list = (TISCreateInputSourceList(filter, true).takeRetainedValue() as NSArray)
print("input sources registered: \(list.count) (2 = parent + .en mode, correct)")
for item in list {
  let src = item as! TISInputSource
  let idPtr = TISGetInputSourceProperty(src, kTISPropertyInputSourceID)
  let id = idPtr.map { Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String } ?? "?"
  print("  source: \(id) enable status: \(TISEnableInputSource(src))")
  if id.hasSuffix(".en") { print("  select \(id) status: \(TISSelectInputSource(src))") }
}
' "$DEST_APP" || echo "WARNING: TIS registration errored; continuing to launch."

# Ensure HIToolbox has exactly the parent + mode entries. Kill
# cfprefsd BEFORE editing (cached prefs can overwrite the edit).
killall cfprefsd 2>/dev/null || true
python3 - <<'PY'
import os, plistlib, subprocess
path = os.path.expanduser("~/Library/Preferences/com.apple.HIToolbox.plist")
try:
    with open(path, "rb") as f:
        prefs = plistlib.load(f)
except Exception:
    prefs = {}
parent = {"Bundle ID": "com.local.inputmethod.TemkarKeys", "InputSourceKind": "Keyboard Input Method"}
mode = {"Bundle ID": "com.local.inputmethod.TemkarKeys", "Input Mode": "com.local.inputmethod.TemkarKeys.en", "InputSourceKind": "Input Mode"}
for key in ("AppleEnabledInputSources", "AppleInputSourceHistory"):
    entries = prefs.get(key) or []
    kept = [e for e in entries if not (isinstance(e, dict) and e.get("Bundle ID") in ("com.local.inputmethod.TemkarKeys", "com.local.inputmethod.AIKeyboard"))]
    prefs[key] = kept + [dict(parent), dict(mode)]
with open(path, "wb") as f:
    plistlib.dump(prefs, f)
subprocess.run(["killall", "cfprefsd"], check=False)
print("HIToolbox: exactly parent + .en mode entries.")
PY
killall TextInputMenuAgent 2>/dev/null || true
killall TextInputSwitcher 2>/dev/null || true

mkdir -p "$HOME/Library/Application Support/TemkarKeys"
if [[ ! -f "$HOME/Library/Application Support/TemkarKeys/context.txt" ]]; then
  echo "Location: Da Nang, Vietnam" > "$HOME/Library/Application Support/TemkarKeys/context.txt"
fi
echo "Updated $DEST_APP (fast sync complete)."
echo "For context-aware replies, follow the TemkarKeys permission setup window."

# Restart the input method and verify the NEW version is the one running.
EXPECTED_VERSION="$(tr -d ' \n' < "$ROOT_DIR/VERSION")"
INSTALLED_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$DEST_APP/Contents/Info.plist" 2>/dev/null || echo unknown)"
echo "TemkarKeys version: expected=$EXPECTED_VERSION installed=$INSTALLED_VERSION"
if [[ "$INSTALLED_VERSION" != "$EXPECTED_VERSION" ]]; then
  echo "ERROR: installed bundle is v$INSTALLED_VERSION, expected v$EXPECTED_VERSION. Re-run: rm -rf build && ./install.sh" >&2
  exit 1
fi

# Verify TIS: expect parent + .en (count 2). NEVER exit on count 2;
# warn and continue to launch on any other count.
echo "Verifying TemkarKeys input sources (expect 2: parent + .en mode)..."
swift -e '
import Carbon
import Foundation
let filter = [kTISPropertyBundleID as String: "com.local.inputmethod.TemkarKeys"] as CFDictionary
let list = (TISCreateInputSourceList(filter, true).takeRetainedValue() as NSArray)
var ids: [String] = []
for item in list {
  let src = item as! TISInputSource
  let idPtr = TISGetInputSourceProperty(src, kTISPropertyInputSourceID)
  ids.append(idPtr.map { Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String } ?? "?")
}
print("input sources registered: \(list.count): \(ids.joined(separator: ", "))")
if ids.contains("com.local.inputmethod.TemkarKeys") && ids.contains("com.local.inputmethod.TemkarKeys.en") {
  print("OK: parent + .en mode (count 2 is correct, not a duplicate).")
} else {
  print("WARNING: expected parent + .en mode; continuing to launch/enable anyway.")
}
' || echo "WARNING: TIS verification errored; continuing to launch."

# Verify signing identity and clear stale Accessibility entries so
# exactly ONE TemkarKeys entry exists (ad-hoc installs accumulated
# duplicates). Same bundle ID: com.local.inputmethod.TemkarKeys.
# Never Full Disk Access.
echo "Preserving existing Accessibility grant (v1.75: no TCC reset on install; only the Accessibility toggle, never Full Disk Access)."
echo "Fresh-TCC manual check only: tccutil reset Accessibility com.local.inputmethod.TemkarKeys, relaunch, Give Permission, expect only Accessibility pane/toggle."
echo "Installed code signing identity:"
codesign -dvv "$DEST_APP" 2>&1 | grep -E '^(Identifier|Authority|TeamIdentifier|Signature)=' || true
codesign --verify --deep --strict "$DEST_APP" && echo "Code signature verified."

# First use opens setup from the input-method process. On later
# installs, launch a separate check so an untrusted returning user
# sees setup as well.
SETUP_ALREADY_SHOWN="$(defaults read com.local.inputmethod.TemkarKeys permissionOnboardingShown 2>/dev/null || echo 0)"
if ! open "$DEST_APP"; then
  echo "ERROR: could not launch $DEST_APP." >&2
  exit 1
fi
if [[ "$SETUP_ALREADY_SHOWN" == "1" ]]; then
  if ! open -n "$DEST_APP" --args --permission-setup-if-untrusted; then
    echo "ERROR: could not check TemkarKeys Accessibility setup." >&2
    exit 1
  fi
fi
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
# Verify a fresh log line if the app writes a log file (warn only).
LOG_FOUND=""
for log in "$HOME/Library/Logs/TemkarKeys.log" "$HOME/Library/Application Support/TemkarKeys/TemkarKeys.log" "/tmp/TemkarKeys.log"; do
  if [[ -f "$log" ]]; then LOG_FOUND="$log"; break; fi
done
if [[ -n "$LOG_FOUND" ]]; then
  echo "Latest log line ($LOG_FOUND): $(tail -n 1 "$LOG_FOUND")"
else
  echo "NOTE: no TemkarKeys log file in known locations; process check is the launch proof."
fi
echo "Typing works without Accessibility; reply context requires the grant."
echo "MANUAL CHECK: picker greyed TemkarKeys rows = already enabled, not duplicates. TemkarKeys should be selected and typing should work."
