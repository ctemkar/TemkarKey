#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

HOME="$TMP/home"
export HOME
src="$TMP/build/TemkarKeys.app"
dest="$HOME/Library/Input Methods"
mkdir -p "$src/Contents" "$dest/AIKeyboard.app/Contents"
cp "$ROOT/Sources/Info.plist" "$src/Contents/Info.plist"
python3 - "$dest/AIKeyboard.app/Contents/Info.plist" <<'PY'
import plistlib, sys
with open(sys.argv[1], "wb") as stream:
    plistlib.dump({"CFBundleIdentifier": "com.local.inputmethod.AIKeyboard"}, stream)
PY
mkdir -p "$HOME/Library/Application Support/AIKeyboard" "$HOME/Library/Preferences"
echo synthetic-history > "$HOME/Library/Application Support/AIKeyboard/history.sqlite"
echo synthetic-wal > "$HOME/Library/Application Support/AIKeyboard/history.sqlite-wal"
echo synthetic-settings > "$HOME/Library/Preferences/com.local.inputmethod.AIKeyboard.plist"
echo old > "$dest/AIKeyboard.app/Contents/old"
echo new > "$src/Contents/new"
bash "$ROOT/install_bundle.sh" "$src" "$dest"
test -f "$dest/TemkarKeys.app/Contents/new"
test ! -e "$dest/AIKeyboard.app"
test "$(cat "$HOME/Library/Application Support/TemkarKeys/history.sqlite")" = synthetic-history
test "$(cat "$HOME/Library/Application Support/TemkarKeys/history.sqlite-wal")" = synthetic-wal
test "$(cat "$HOME/Library/Preferences/com.local.inputmethod.TemkarKeys.plist")" = synthetic-settings
test "$(readlink "$HOME/Applications/TemkarKeys.app")" = "$dest/TemkarKeys.app"
python3 - "$dest/TemkarKeys.app/Contents/Info.plist" <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as stream:
    info = plistlib.load(stream)
assert info["CFBundleIdentifier"] == "com.local.inputmethod.TemkarKeys"
assert info["CFBundleDisplayName"] == info["CFBundleName"] == "TemkarKeys"
PY

echo newer-history > "$HOME/Library/Application Support/TemkarKeys/history.sqlite"
echo newer-settings > "$HOME/Library/Preferences/com.local.inputmethod.TemkarKeys.plist"
bash "$ROOT/install_bundle.sh" "$src" "$dest"
test "$(cat "$HOME/Library/Application Support/TemkarKeys/history.sqlite")" = newer-history
test "$(cat "$HOME/Library/Preferences/com.local.inputmethod.TemkarKeys.plist")" = newer-settings

mkdir -p "$dest/AIKeyboard.app/Contents"
python3 - "$dest/AIKeyboard.app/Contents/Info.plist" <<'PY'
import plistlib, sys
with open(sys.argv[1], "wb") as stream:
    plistlib.dump({"CFBundleIdentifier": "example.unrelated"}, stream)
PY
if bash "$ROOT/install_bundle.sh" "$src" "$dest" 2>/dev/null; then
  echo "Unexpectedly replaced an unrelated legacy bundle" >&2
  exit 1
fi
test -f "$dest/AIKeyboard.app/Contents/Info.plist"
echo "Install migration OK"
