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

# Clean duplicate copies (v1.72): greyed TemkarKeys rows in the Input
# Sources picker are already-added or broken/stale copies outside
# ~/Library/Input Methods, from the same duplicate-identity problem as
# Accessibility. Remove them, unregister stale LaunchServices paths,
# and register exactly one input source: $DEST_APP.
echo "Cleaning duplicate TemkarKeys copies outside ~/Library/Input Methods..."
while IFS= read -r -d '' dup; do
  [[ -e "$dup" ]] || continue
  [[ "$dup" == "$DEST_APP" ]] && continue
  echo "Removing duplicate copy: $dup"
  if [[ -x "$LSREGISTER" ]]; then "$LSREGISTER" -u "$dup" 2>/dev/null || true; fi
  rm -rf "$dup" 2>/dev/null || echo "WARNING: could not remove $dup; remove it manually (sudo may be needed) or it may stay greyed/duplicate in Input Sources." >&2
done < <(find "$HOME/Downloads" "$HOME/Desktop" "$HOME/Applications" "$DEST_DIR" -maxdepth 5 \( -name "TemkarKeys.app" -o -name "AIKeyboard.app" \) -print0 2>/dev/null)
for dup in "/Applications/TemkarKeys.app" "/Applications/AIKeyboard.app"; do if [[ -e "$dup" ]]; then echo "ERROR: stale copy in protected /Applications: $dup"; if [[ -x "$LSREGISTER" ]]; then "$LSREGISTER" -u "$dup" 2>/dev/null || true; fi; echo "Drag it to Trash in Finder (installer never requests Full Disk Access), then re-run install."; exit 1; fi; done
if [[ -x "$LSREGISTER" ]]; then
  "$LSREGISTER" -dump 2>/dev/null | grep -Eo '/[^"]*(TemkarKeys|AIKeyboard)\.app' | sort -u | while read -r stale; do
    if [[ "$stale" != "$DEST_APP" ]]; then
      echo "Unregistering stale path: $stale"
      "$LSREGISTER" -u "$stale" 2>/dev/null || true
    fi
  done || true
  "$LSREGISTER" -f "$DEST_APP" || true
fi
echo "Rebuilding LaunchServices (user+local domains)..."
if [[ -x "$LSREGISTER" ]]; then "$LSREGISTER" -kill -r -domain user -domain local 2>/dev/null || true; "$LSREGISTER" -f "$DEST_APP" || true; fi
killall cfprefsd 2>/dev/null || true
killall TextInputMenuAgent 2>/dev/null || true
killall TextInputSwitcher 2>/dev/null || true

# v1.73: ALWAYS register exactly one input source (skipping when already
# enabled left greyed duplicates untouched on a real Mac).
if true; then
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
seen=set(); deduped=[]
for item in enabled:
    bid=item.get("Bundle ID","")
    if bid=="com.local.inputmethod.AIKeyboard": continue
    key=(bid,item.get("InputSourceKind",""),item.get("Input Mode",""))
    if bid=="com.local.inputmethod.TemkarKeys" and key in seen: continue
    seen.add(key); deduped.append(item)
changed = deduped != enabled
enabled = deduped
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
echo "For context-aware replies, follow the TemkarKeys permission setup window."


# Restart the input method and verify the NEW version is the one running.
EXPECTED_VERSION="$(tr -d ' \n' < "$ROOT_DIR/VERSION")"
INSTALLED_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$DEST_APP/Contents/Info.plist" 2>/dev/null || echo unknown)"
echo "TemkarKeys version: expected=$EXPECTED_VERSION installed=$INSTALLED_VERSION"
if [[ "$INSTALLED_VERSION" != "$EXPECTED_VERSION" ]]; then
  echo "ERROR: installed bundle is v$INSTALLED_VERSION, expected v$EXPECTED_VERSION. Re-run: rm -rf build && ./install.sh" >&2
  exit 1
fi
echo "Verifying exactly one TemkarKeys input source..."
swift -e 'import Carbon; let f = [kTISPropertyBundleID as String: "com.local.inputmethod.TemkarKeys"] as CFDictionary; let list = TISCreateInputSourceList(f, false)?.takeRetainedValue() as? [TISInputSource] ?? []; print("TemkarKeys input sources registered: \(list.count)"); if list.count != 1 { print("WARNING: expected exactly 1 TemkarKeys input source; greyed duplicates are stale/broken copies outside ~/Library/Input Methods.") }' || echo "WARNING: could not verify input source count." >&2

# Verify the installed signing identity and clear stale Accessibility
# entries before the one-click prompt, so exactly ONE TemkarKeys entry
# exists (ad-hoc installs accumulated duplicates). Same bundle ID:
# com.local.inputmethod.TemkarKeys. This means permission is re-granted
# once after install via the single Give Permission button.
echo "Resetting Accessibility entries (tccutil; never Full Disk Access)..."
tccutil reset Accessibility com.local.inputmethod.TemkarKeys || echo "WARNING: tccutil reset failed; remove duplicate Accessibility rows with the minus button."
echo "Installed code signing identity:"
codesign -dvv "$DEST_APP" 2>&1 | grep -E '^(Identifier|Authority|TeamIdentifier|Signature)=' || true
codesign --verify --deep --strict "$DEST_APP" && echo "Code signature verified."

# First use opens setup from the input-method process. On later installs,
# launch a separate check so an untrusted returning user sees setup as well.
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

echo "Typing works without Accessibility; reply context requires the grant."
