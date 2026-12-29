#!/usr/bin/env bash
# cleanup_duplicates.sh must remove copies in the known install locations,
# unregister their exact LaunchServices paths (including stale ones with
# spaces), keep the final copy, and (v1.77, TCC) never touch anything
# elsewhere in the home folder. Runs in a temp tree with a stub lsregister:
# safe on the self-hosted Mac.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
FAKE_HOME="$TMP/home"; SYS="$TMP/system"; REPO="$FAKE_HOME/Documents/clone"
export HOME="$FAKE_HOME"
DEST="$FAKE_HOME/Library/Input Methods/TemkarKeys.app"
mkdir -p "$DEST/Contents"

dups=(
  "$FAKE_HOME/Library/Input Methods/AIKeyboard.app"
  "$SYS/Library/Input Methods/TemkarKeys.app"
  "$SYS/Applications/TemkarKeys.app"
  "$SYS/Applications/AIKeyboard.app"
  "$REPO/build/TemkarKeys.app"
)
# Outside the install locations: must be left alone.
outside=(
  "$FAKE_HOME/Downloads/TemkarKeys.app"
  "$FAKE_HOME/Documents/other/build/TemkarKeys.app"
  "$FAKE_HOME/Library/Containers/x/TemkarKeys.app"
  "$FAKE_HOME/.Trash/TemkarKeys.app"
)
for d in "${dups[@]}" "${outside[@]}"; do mkdir -p "$d/Contents"; done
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
  printf 'path: %s\n' "$DEST" "$SYS/Library/Input Methods/TemkarKeys.app" "$FAKE_HOME/.Trash/TemkarKeys.app" "$SYS/Applications/Gone/TemkarKeys.app" "$SYS/Applications/Other.app"
  printf 'path: %s (0x1a2b)\n' "$FAKE_HOME/Applications/Old Input Methods/AIKeyboard.app"
fi
EOF
chmod +x "$TMP/lsregister"

LSREGISTER_BIN="$TMP/lsregister" CLEANUP_SYSTEM_ROOT="$SYS" \
CLEANUP_NO_SUDO=1 CLEANUP_SKIP_KILLALL=1 \
  bash "$ROOT/cleanup_duplicates.sh" "$DEST" "$REPO" > "$TMP/out.txt"
cat "$TMP/out.txt"

[[ -d "$DEST" ]] || { echo "FAIL: final copy was removed"; exit 1; }
for d in "${dups[@]}" "$FAKE_HOME/Applications/TemkarKeys.app"; do
  if [[ -e "$d" || -L "$d" ]]; then echo "FAIL: duplicate survived: $d"; exit 1; fi
done
for d in "${outside[@]}" "$SYS/Applications/Other.app"; do
  [[ -d "$d" ]] || { echo "FAIL: touched a path outside scope: $d"; exit 1; }
done
# Exact-path unregister for stale entries, no database reset, final registration.
grep -Fxq -- "-u $SYS/Applications/Gone/TemkarKeys.app" "$LSREGISTER_LOG"
grep -Fxq -- "-u $SYS/Library/Input Methods/TemkarKeys.app" "$LSREGISTER_LOG"
grep -Fxq -- "-u $FAKE_HOME/Applications/Old Input Methods/AIKeyboard.app" "$LSREGISTER_LOG"
if grep -Fq -- ".Trash" "$LSREGISTER_LOG"; then echo "FAIL: unregistered out-of-scope path"; exit 1; fi
if grep -Fq -- "-kill" "$LSREGISTER_LOG"; then echo "FAIL: LaunchServices reset"; exit 1; fi
grep -Fxq -- "-f $DEST" "$LSREGISTER_LOG"
if grep -Fxq -- "-u $DEST" "$LSREGISTER_LOG"; then echo "FAIL: final copy unregistered"; exit 1; fi
grep -q "MANUAL CHECK" "$TMP/out.txt"

# Idempotent: a second run finds nothing to remove and still succeeds.
LSREGISTER_BIN="$TMP/lsregister" CLEANUP_SYSTEM_ROOT="$SYS" \
CLEANUP_NO_SUDO=1 CLEANUP_SKIP_KILLALL=1 \
  bash "$ROOT/cleanup_duplicates.sh" "$DEST" > "$TMP/out2.txt"
[[ -d "$DEST" ]]
echo "PASS: cleanup_duplicates removes install-location copies only"
