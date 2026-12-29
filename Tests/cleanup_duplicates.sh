#!/usr/bin/env bash
# v1.75 regression: cleanup_duplicates.sh must find and remove copies in
# every place v1.72-v1.74 missed, unregister exact LaunchServices paths
# (including stale ones with spaces), rebuild with lsregister -kill -r,
# and keep exactly the final installed copy. Runs entirely in a temp
# tree with stub lsregister/mdfind: safe on the self-hosted Mac, it
# never scans or deletes anything in the real home directory.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
FAKE_HOME="$TMP/home"; SYS="$TMP/system"; VOL="$TMP/volume"
DEST="$FAKE_HOME/Library/Input Methods/TemkarKeys.app"
mkdir -p "$DEST/Contents"

# Duplicates in all the missed locations.
dups=(
  "$FAKE_HOME/Library/Input Methods/AIKeyboard.app"
  "$SYS/Library/Input Methods/TemkarKeys.app"
  "$SYS/Applications/TemkarKeys.app"
  "$SYS/Applications/AIKeyboard.app"
  "$FAKE_HOME/Downloads/a/b/c/d/e/f/TemkarKeys.app"
  "$FAKE_HOME/Documents/clone/build/TemkarKeys.app"
  "$FAKE_HOME/actions-runner/_work/TemkarKeys/TemkarKeys/build/TemkarKeys.app"
  "$FAKE_HOME/Library/Developer/Xcode/DerivedData/x/Build/Products/Debug/AIKeyboard.app"
  "$FAKE_HOME/.Trash/TemkarKeys.app"
  "$TMP/tmpclone/TemkarKeys.app"
)
for d in "${dups[@]}"; do mkdir -p "$d/Contents"; done
# Copy only Spotlight knows about (outside the find roots).
mkdir -p "$VOL/TemkarKeys.app/Contents"
# Symlink in ~/Applications pointing at the final copy (second path).
mkdir -p "$FAKE_HOME/Applications"
ln -s "$DEST" "$FAKE_HOME/Applications/TemkarKeys.app"
# Unrelated app must survive.
mkdir -p "$SYS/Applications/Other.app/Contents"

# Stub lsregister: log every call; -dump lists the final copy, two
# on-disk duplicates, and stale paths that no longer exist.
export LSREGISTER_LOG="$TMP/lsregister.log"; : > "$LSREGISTER_LOG"
cat > "$TMP/lsregister" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "$LSREGISTER_LOG"
if [[ "\${1:-}" == "-dump" ]]; then
  printf 'path: %s\n' "$DEST" "$SYS/Library/Input Methods/TemkarKeys.app" "$FAKE_HOME/.Trash/TemkarKeys.app" "$TMP/gone/Input Methods/TemkarKeys.app" "$TMP/gone2/AIKeyboard.app" "$SYS/Applications/Other.app"
fi
EOF
chmod +x "$TMP/lsregister"
cat > "$TMP/mdfind" <<EOF
#!/usr/bin/env bash
echo "$VOL/TemkarKeys.app"
echo "$DEST"
EOF
chmod +x "$TMP/mdfind"

LSREGISTER_BIN="$TMP/lsregister" MDFIND_BIN="$TMP/mdfind" \
CLEANUP_SCAN_ROOTS="$FAKE_HOME:$SYS:$TMP/tmpclone" \
CLEANUP_NO_SUDO=1 CLEANUP_SKIP_KILLALL=1 \
  bash "$ROOT/cleanup_duplicates.sh" "$DEST" "$FAKE_HOME/Documents/clone" > "$TMP/out.txt"
cat "$TMP/out.txt"

[[ -d "$DEST" ]] || { echo "FAIL: final copy was removed"; exit 1; }
for d in "${dups[@]}" "$VOL/TemkarKeys.app" "$FAKE_HOME/Applications/TemkarKeys.app"; do
  if [[ -e "$d" || -L "$d" ]]; then echo "FAIL: duplicate survived: $d"; exit 1; fi
done
[[ -d "$SYS/Applications/Other.app" ]] || { echo "FAIL: unrelated app removed"; exit 1; }
# Exact-path unregister for stale entries, rebuild, final registration.
grep -Fxq -- "-u $TMP/gone/Input Methods/TemkarKeys.app" "$LSREGISTER_LOG"
grep -Fxq -- "-u $SYS/Library/Input Methods/TemkarKeys.app" "$LSREGISTER_LOG"
grep -Fxq -- "-kill -r" "$LSREGISTER_LOG"
grep -Fxq -- "-f $DEST" "$LSREGISTER_LOG"
if grep -Fxq -- "-u $DEST" "$LSREGISTER_LOG"; then echo "FAIL: final copy unregistered"; exit 1; fi
grep -q "MANUAL CHECK" "$TMP/out.txt"

# Idempotent: a second run finds nothing to remove and still succeeds.
LSREGISTER_BIN="$TMP/lsregister" MDFIND_BIN="$TMP/mdfind" \
CLEANUP_SCAN_ROOTS="$FAKE_HOME:$SYS" CLEANUP_NO_SUDO=1 CLEANUP_SKIP_KILLALL=1 \
  bash "$ROOT/cleanup_duplicates.sh" "$DEST" > "$TMP/out2.txt"
[[ -d "$DEST" ]]
echo "PASS: cleanup_duplicates removes all copies except the final one"
