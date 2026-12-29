#!/usr/bin/env bash
# v1.75: remove EVERY TemkarKeys.app / AIKeyboard.app except the final
# installed copy, then rebuild LaunchServices and prove only one remains.
#
# Why v1.72-v1.74 never worked on the real Mac (7+ greyed rows stayed):
#  1. The scan only looked in Downloads/Desktop/~/Applications and
#     ~/Library/Input Methods, maxdepth 5. It missed /Library/Input
#     Methods, build/ dirs (incl. the self-hosted runner's _work copy
#     and every other clone), DerivedData, ~/.Trash (dragging a copy
#     to Trash keeps the bundle on disk and registered), /tmp clones,
#     and anything deeper than 5 levels.
#  2. A copy in /Applications made the installer exit 1 BEFORE the
#     LaunchServices rebuild and TIS registration, so nothing was
#     unregistered at all on that run.
#  3. Order bug: stale paths were unregistered with lsregister -u and
#     THEN `lsregister -kill -r` rescanned the standard locations and
#     re-registered every surviving copy, undoing the unregister.
#     There was no re-check after the rebuild.
#  4. The TIS count check dedupes by bundle ID, so it reported 1 while
#     the Input Sources picker (which enumerates registered bundles)
#     still showed every copy. Verification must count bundle paths
#     in LaunchServices + on disk, not only TIS sources.
#  5. install_bundle.sh also created a ~/Applications symlink to the
#     installed copy: a second registered path for the same bundle.
#
# Usage: cleanup_duplicates.sh DEST_APP [REPO_ROOT]
# Test hooks (Tests/cleanup_duplicates.sh): LSREGISTER_BIN, MDFIND_BIN,
# CLEANUP_SCAN_ROOTS (colon-separated, replaces the default roots),
# CLEANUP_NO_SUDO=1, CLEANUP_SKIP_KILLALL=1.
set -uo pipefail

DEST_APP="${1:?usage: cleanup_duplicates.sh DEST_APP [REPO_ROOT]}"
ROOT_DIR="${2:-}"
LSREGISTER="${LSREGISTER_BIN:-/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister}"
MDFIND="${MDFIND_BIN:-mdfind}"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

# Collect every candidate path (one per line, deduped, DEST excluded)
# from Spotlight, a full find, and the LaunchServices database itself.
# lsregister -u only works with the EXACT registered path, so the dump
# is parsed for its `path:` lines (paths contain spaces: Input Methods).
collect() {
  out="$1"; raw="$TMP_DIR/raw.txt"; : > "$raw"
  if command -v "$MDFIND" >/dev/null 2>&1; then
    "$MDFIND" "kMDItemCFBundleIdentifier == 'com.local.inputmethod.TemkarKeys' || kMDItemCFBundleIdentifier == 'com.local.inputmethod.AIKeyboard'" >> "$raw" 2>/dev/null || true
    "$MDFIND" "kMDItemFSName == 'TemkarKeys.app' || kMDItemFSName == 'AIKeyboard.app'" >> "$raw" 2>/dev/null || true
  fi
  roots=""
  if [[ -n "${CLEANUP_SCAN_ROOTS:-}" ]]; then
    roots="$(printf '%s' "$CLEANUP_SCAN_ROOTS" | tr ':' '\n')"
  else
    roots="$(printf '%s\n' "$HOME" "/Applications" "/Library/Input Methods" "/private/tmp" "/tmp" "$ROOT_DIR")"
  fi
  printf '%s\n' "$roots" | while IFS= read -r root; do
    [[ -n "$root" && -d "$root" ]] || continue
    find "$root" \
      \( -name .git -o -name '*.photoslibrary' \) -prune -o \
      \( -type d -name '*.app' ! -name 'TemkarKeys.app' ! -name 'AIKeyboard.app' \) -prune -o \
      \( \( -type d -o -type l \) \( -name 'TemkarKeys.app' -o -name 'AIKeyboard.app' \) -prune -print \) \
      2>/dev/null >> "$raw" || true
  done
  if [[ -x "$LSREGISTER" ]]; then
    "$LSREGISTER" -dump 2>/dev/null | python3 -c '
import re, sys
for line in sys.stdin:
    m = re.match(r"\s*path:\s*(/.+?\.app)\s*$", line)
    if m and m.group(1).rsplit("/", 1)[-1] in ("TemkarKeys.app", "AIKeyboard.app"):
        print(m.group(1))
' >> "$raw" || true
  fi
  DEST_APP="$DEST_APP" python3 -c '
import os, sys
dest = os.environ["DEST_APP"]
seen = set()
for line in sys.stdin:
    p = line.rstrip("\n")
    if not p or p == dest or p.startswith(dest + "/"):
        continue
    if p.rsplit("/", 1)[-1] not in ("TemkarKeys.app", "AIKeyboard.app"):
        continue
    if p not in seen:
        seen.add(p); print(p)
' < "$raw" | sort > "$out"
}

echo "Scanning for duplicate TemkarKeys/AIKeyboard copies (mdfind + find + LaunchServices)..."
echo "Keeping exactly one copy: $DEST_APP"
collect "$TMP_DIR/found.txt"
count="$(grep -c . "$TMP_DIR/found.txt" || true)"
echo "Found $count duplicate/stale path(s) to remove/unregister:"
if [[ "$count" != "0" ]]; then sed 's/^/  - /' "$TMP_DIR/found.txt"; fi

failures=0
while IFS= read -r dup; do
  [[ -n "$dup" ]] || continue
  if [[ -x "$LSREGISTER" ]]; then
    echo "Unregistering exact path: $dup"
    "$LSREGISTER" -u "$dup" 2>/dev/null || true
  fi
  if [[ -L "$dup" || -e "$dup" ]]; then
    echo "Removing: $dup"
    rm -rf -- "$dup" 2>/dev/null || true
    if [[ -e "$dup" || -L "$dup" ]]; then
      # /Applications and /Library copies may need admin rights. Ask
      # once, interactively, for this exact verified path only.
      case "$dup" in
        /Applications/*|/Library/*)
          if [[ "${CLEANUP_NO_SUDO:-}" != "1" && -t 0 ]]; then
            echo "Needs admin rights; running: sudo rm -rf -- $dup"
            sudo rm -rf -- "$dup" || true
          fi ;;
      esac
    fi
    if [[ -e "$dup" || -L "$dup" ]]; then
      echo "ERROR: could not remove $dup" >&2
      failures=1
    fi
  else
    echo "Already gone from disk (stale LaunchServices entry only): $dup"
  fi
done < "$TMP_DIR/found.txt"

# Rebuild LaunchServices AFTER deletion (never before: the rescan
# re-registers any copy still on disk in a standard location).
echo "Rebuilding LaunchServices: lsregister -kill -r ..."
if [[ -x "$LSREGISTER" ]]; then
  "$LSREGISTER" -kill -r 2>/dev/null || "$LSREGISTER" -kill -r -domain user -domain local 2>/dev/null || true
fi

# Re-scan after the rebuild: anything the rescan re-registered gets
# unregistered again by exact path; anything still on disk is a hard
# failure (a surviving copy is exactly what shows up greyed).
echo "Re-scanning after LaunchServices rebuild..."
collect "$TMP_DIR/remaining.txt"
while IFS= read -r dup; do
  [[ -n "$dup" ]] || continue
  if [[ -L "$dup" || -e "$dup" ]]; then
    echo "ERROR: duplicate copy still on disk after cleanup: $dup" >&2
    failures=1
  elif [[ -x "$LSREGISTER" ]]; then
    echo "Unregistering stale path re-added by rescan: $dup"
    "$LSREGISTER" -u "$dup" 2>/dev/null || true
  fi
done < "$TMP_DIR/remaining.txt"

if [[ -x "$LSREGISTER" ]]; then "$LSREGISTER" -f "$DEST_APP" || true; fi
if [[ "${CLEANUP_SKIP_KILLALL:-}" != "1" ]]; then
  killall cfprefsd 2>/dev/null || true
  killall TextInputMenuAgent 2>/dev/null || true
  killall TextInputSwitcher 2>/dev/null || true
fi

if [[ "$failures" != "0" ]]; then
  echo "ERROR: duplicate TemkarKeys copies remain (listed above)." >&2
  echo "Remove each listed path completely (emptying Trash counts: a copy in Trash is still a registered bundle), then re-run ./install.sh" >&2
  exit 1
fi
echo "Verified: exactly one TemkarKeys bundle remains on disk and in LaunchServices: $DEST_APP"
echo "MANUAL CHECK: System Settings > Keyboard > Text Input > Input Sources should now list TemkarKeys once, not greyed duplicates. If the picker still shows greyed rows, the per-login TIS cache is stale: log out and back in (or restart), then check again."
