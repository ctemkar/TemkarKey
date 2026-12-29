#!/usr/bin/env bash
set -euo pipefail

src="$1"
dest_dir="$2"
dest="$dest_dir/TemkarKeys.app"
legacy="$dest_dir/AIKeyboard.app"
bundle_id="com.local.inputmethod.TemkarKeys"
old_bundle_id="com.local.inputmethod.AIKeyboard"

check_bundle() {
  python3 - "$1/Contents/Info.plist" "$2" <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as stream:
    actual = plistlib.load(stream).get("CFBundleIdentifier")
if actual != sys.argv[2]:
    raise SystemExit(f"Unexpected bundle identifier in {sys.argv[1]}: {actual!r}")
PY
}

check_bundle "$src" "$bundle_id"
if [[ -L "$dest" || -L "$legacy" ]]; then
  echo "Refusing to replace a symlinked input method bundle." >&2
  exit 1
fi
if [[ -e "$legacy" ]]; then check_bundle "$legacy" "$old_bundle_id"; fi
mkdir -p "$dest_dir"
rsync -a --delete "$src/" "$dest/"
check_bundle "$dest" "$bundle_id"
if [[ -e "$legacy" ]]; then rm -rf "$legacy"; fi

old_support="$HOME/Library/Application Support/AIKeyboard"
new_support="$HOME/Library/Application Support/TemkarKeys"
if [[ -d "$old_support" && ! -e "$new_support" ]]; then
  mkdir -p "$new_support"
  rsync -a "$old_support/" "$new_support/"
fi
old_prefs="$HOME/Library/Preferences/$old_bundle_id.plist"
new_prefs="$HOME/Library/Preferences/$bundle_id.plist"
if [[ -f "$old_prefs" && ! -e "$new_prefs" ]]; then cp -p "$old_prefs" "$new_prefs"; fi

# v1.75: no ~/Applications symlink. A second registered path for the
# same bundle is a duplicate input source; cleanup_duplicates.sh
# removes any symlink left by older versions.
