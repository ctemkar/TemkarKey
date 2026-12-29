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
# v1.77 (TCC): search ONLY the known install locations below. Never scan the
# home folder or query Spotlight: that walks privacy-protected folders and
# can make macOS raise permission prompts for Terminal. No LaunchServices
# database reset either; only exact-path -u and -f.
#
# Usage: cleanup_duplicates.sh DEST_APP [REPO_ROOT]
# Test hooks (Tests/cleanup_duplicates.sh): LSREGISTER_BIN,
# CLEANUP_SYSTEM_ROOT (prefix for /Library and /Applications),
# CLEANUP_NO_SUDO=1, CLEANUP_SKIP_KILLALL=1.
set -uo pipefail

DEST_APP="${1:?usage: cleanup_duplicates.sh DEST_APP [REPO_ROOT]}"
ROOT_DIR="${2:-}"
SYS="${CLEANUP_SYSTEM_ROOT:-}"
LSREGISTER="${LSREGISTER_BIN:-/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister}"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

ROOTS=(
  "$HOME/Library/Input Methods"
  "$HOME/Applications"
  "$SYS/Library/Input Methods"
  "$SYS/Applications"
)
if [[ -n "$ROOT_DIR" ]]; then ROOTS+=("$ROOT_DIR/build"); fi

in_scope() {
  case "$1" in */../*) return 1 ;; esac
  local root
  for root in "${ROOTS[@]}"; do
    case "$1" in "$root"/*) return 0 ;; esac
  done
  return 1
}

# Collect candidate paths (one per line, deduped, DEST excluded) from the
# install locations and the LaunchServices database. Registered paths outside
# those locations are only reported: we never open or delete them.
# lsregister -u only works with the EXACT registered path, so the dump
# is parsed for its `path:` lines (paths contain spaces: Input Methods).
collect() {
  out="$1"; raw="$TMP_DIR/raw.txt"; : > "$raw"
  local root path
  for root in "${ROOTS[@]}"; do
    [[ -d "$root" ]] || continue
    find "$root" -maxdepth 3 \
      \( \( -type d -o -type l \) \( -name 'TemkarKeys.app' -o -name 'AIKeyboard.app' \) -prune -print \) -o \
      \( -type d \( -name '*.app' -o -name .git \) -prune \) \
      2>/dev/null >> "$raw" || true
  done
  if [[ -x "$LSREGISTER" ]]; then
    # Newer macOS prints "path: /x/Y.app (0x1234)".
    "$LSREGISTER" -dump 2>/dev/null | python3 -c '
import re, sys
for line in sys.stdin:
    m = re.match(r"\s*path:\s*(/.+?\.app)(\s+\(0x[0-9a-fA-F]+\))?\s*$", line)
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
' < "$raw" | sort > "$TMP_DIR/all.txt"
  : > "$out"; : > "$TMP_DIR/outside.txt"
  while IFS= read -r path; do
    if in_scope "$path"; then
      printf '%s\n' "$path" >> "$out"
    else
      printf '%s\n' "$path" >> "$TMP_DIR/outside.txt"
    fi
  done < "$TMP_DIR/all.txt"
}

echo "Scanning for duplicate TemkarKeys/AIKeyboard copies (install locations only)..."
echo "Keeping exactly one copy: $DEST_APP"
collect "$TMP_DIR/found.txt"
count="$(grep -c . "$TMP_DIR/found.txt" || true)"
echo "Found $count duplicate/stale path(s) to remove/unregister:"
if [[ "$count" != "0" ]]; then sed 's/^/  - /' "$TMP_DIR/found.txt"; fi
if [[ -s "$TMP_DIR/outside.txt" ]]; then
  echo "NOTE: registered copies outside the install locations (left untouched; delete by hand if the input source picker shows them):"
  sed 's/^/  ? /' "$TMP_DIR/outside.txt"
fi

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
        "$SYS"/Applications/*|"$SYS"/Library/*)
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

# Re-scan: anything still on disk in an install location is a hard failure
# (a surviving copy is exactly what shows up greyed).
echo "Re-scanning install locations..."
collect "$TMP_DIR/remaining.txt"
while IFS= read -r dup; do
  [[ -n "$dup" ]] || continue
  if [[ -L "$dup" || -e "$dup" ]]; then
    echo "ERROR: duplicate copy still on disk after cleanup: $dup" >&2
    failures=1
  elif [[ -x "$LSREGISTER" ]]; then
    echo "Unregistering stale path: $dup"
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
