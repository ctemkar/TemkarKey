#!/usr/bin/env bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_SRC="$ROOT_DIR/build/TemkarKeys.app"
DEST_DIR="$HOME/Library/Input Methods"
DEST_APP="$DEST_DIR/TemkarKeys.app"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

if [[ ! -d "$APP_SRC" ]]; then
  echo "Build output not found at $APP_SRC. Run ./build.sh first." >&2
  exit 1
fi

mkdir -p "$DEST_DIR"
# Stop any running copy so the bundle can be replaced in place. Match the
# executable inside the bundle; never match unrelated apps.
pkill -f "TemkarKeys.app/Contents/MacOS/AIKeyboard" 2>/dev/null || true
pkill -f "AIKeyboard.app/Contents/MacOS/AIKeyboard" 2>/dev/null || true
sleep 1

# Install the freshly built bundle (fast file sync, no rsync/FDA).
bash "$ROOT_DIR/install_bundle.sh" "$APP_SRC" "$DEST_APP"

# v1.75: remove EVERY other TemkarKeys.app/AIKeyboard.app copy
# (mdfind + full find + LaunchServices dump: /Library/Input Methods,
# /Applications, ~/Applications, Downloads, build dirs incl. the
# self-hosted runner _work copy, DerivedData, Trash), print the list,
# unregister exact paths, lsregister -kill -r AFTER deletion, re-scan,
# kill cfprefsd/TextInputMenuAgent, fail only if a duplicate survives.
# See cleanup_duplicates.sh for why v1.72-v1.74 cleanup never worked.
bash "$ROOT_DIR/cleanup_duplicates.sh" "$DEST_APP" "$ROOT_DIR"

# ALWAYS register, enable and select the input source (v1.73/v1.75).
# TIS returns TWO sources for one correct install: the parent
# com.local.inputmethod.TemkarKeys and its mode
# com.local.inputmethod.TemkarKeys.en. Count 2 is CORRECT, not a
# duplicate (v1.73/v1.74 exited on it before launching, so the app
# never ran and the log stopped at v1.71).
if [[ -x "$LSREGISTER" ]]; then "$LSREGISTER" -f "$DEST_APP" || true; fi
swift -e '
import Carbon
import Foundation
let url = URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL
let status = TISRegisterInputSource(url)
print("TISRegisterInputSource status: \(status)")
let filter = [kTISPropertyBundleID as String: "com.local.inputmethod.TemkarKeys"] as CFDictionary
let list = (TISCreateInputSourceList(filter, true).takeRetainedValue() as NSArray)
print("input sources registered: \(list.count) (2 = parent + .en mode, correct)")
for item in list {
  let src = item as! TISInputSource
  let idPtr = TISGetInputSourceProperty(src, kTISPropertyInputSourceID)
  let id = idPtr.map { Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String } ?? "?"
  print("  source: \(id) enable status: \(TISEnableInputSource(src))")
  if id.hasSuffix(".en") {
    print("  select \(id) status: \(TISSelectInputSource(src))")
  }
}
' "$DEST_APP" || echo "WARNING: TIS registration step reported an error; continuing to launch."

# Dedupe HIToolbox enabled sources so exactly one TemkarKeys entry is
# enabled. Kill cfprefsd BEFORE editing the plist (otherwise its cached
# prefs can overwrite the edit) and again after. Greyed rows in the
# Input Sources picker are already-enabled entries, not duplicates.
killall cfprefsd 2>/dev/null || true
python3 - <<'PY'
import os, plistlib, subprocess
path = os.path.expanduser("~/Library/Preferences/com.apple.HIToolbox.plist")
try:
    with open(path, "rb") as f:
        prefs = plistlib.load(f)
except Exception:
    prefs = {}
key = "AppleEnabledInputSources"
sources = prefs.get(key, [])
seen = False
kept = []
for entry in sources:
    bundle = entry.get("Bundle ID") if isinstance(entry, dict) else None
    if bundle in ("com.local.inputmethod.TemkarKeys", "com.local.inputmethod.AIKeyboard"):
        if seen:
            continue
        seen = True
        entry = dict(entry)
        entry["Bundle ID"] = "com.local.inputmethod.TemkarKeys"
    kept.append(entry)
if kept != sources:
    prefs[key] = kept
    with open(path, "wb") as f:
        plistlib.dump(prefs, f)
    subprocess.run(["killall", "cfprefsd"], check=False)
    print("Deduped HIToolbox AppleEnabledInputSources.")
PY
killall TextInputMenuAgent 2>/dev/null || true
killall TextInputSwitcher 2>/dev/null || true

mkdir -p "$HOME/Library/Application Support/TemkarKeys"
if [[ ! -f "$HOME/Library/Application Support/TemkarKeys/context.txt" ]]; then
  echo "Location: Da Nang, Vietnam" > "$HOME/Library/Application Support/TemkarKeys/context.txt"
fi
echo "Updated $DEST_APP (fast sync complete)."
echo "For context-aware replies, follow the TemkarKeys permission setup window."

# Verify the installed bundle is the NEW version.
EXPECTED_VERSION="$(tr -d ' \n' < "$ROOT_DIR/VERSION")"
INSTALLED_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$DEST_APP/Contents/Info.plist")"
echo "TemkarKeys version: expected=$EXPECTED_VERSION installed=$INSTALLED_VERSION"
if [[ "$INSTALLED_VERSION" != "$EXPECTED_VERSION" ]]; then
  echo "ERROR: installed bundle is v$INSTALLED_VERSION, expected v$EXPECTED_VERSION. Re-run: rm -rf build && ./build.sh && ./install.sh"
  exit 1
fi

# Verify TIS sources: expect parent + .en mode (count 2). NEVER exit
# on count 2; warn and continue to launch on any other count, because
# launching/enabling is what makes the source usable.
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
  print("OK: parent + .en mode registered (count 2 is correct, not a duplicate).")
} else {
  print("WARNING: expected parent + .en mode; continuing to launch/enable anyway.")
}
' || echo "WARNING: TIS verification step errored; continuing to launch."

# Verify signing identity and clear stale Accessibility entries so
# exactly ONE TemkarKeys entry exists. Never Full Disk Access.
echo "Resetting Accessibility entries (tccutil; never Full Disk Access)..."
tccutil reset Accessibility com.local.inputmethod.TemkarKeys || echo "WARNING: tccutil reset failed; remove duplicate Accessibility rows with the minus button."
echo "Installed code signing identity:"
codesign -dvv "$DEST_APP" 2>&1 | grep -E '^(Identifier|Authority|TeamIdentifier|Signature)=' || true
codesign --verify --deep --strict "$DEST_APP" && echo "Code signature verified."

# Launch the app (v1.73/v1.74 never reached this: they exited on the
# correct TIS count of 2). First use opens setup from the input-method
# process; later installs check setup for untrusted returning users.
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
  echo "NOTE: no TemkarKeys log file found in known locations; process check above is the launch proof."
fi
echo "Typing works without Accessibility; reply context requires the grant."
echo "MANUAL CHECK: Input Sources picker greyed TemkarKeys rows = already enabled, not duplicates. TemkarKeys should be selected and typing should work."
