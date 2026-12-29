#!/usr/bin/env bash
# The TCC guard must pass on this tree and fail for each planted violation.
# Plants go into a temp copy only; nothing here is committed or executed.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GUARD="$ROOT/scripts/check_no_tcc_triggers.sh"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

fresh() {
  rm -rf "$TMP/tree"; mkdir -p "$TMP/tree"
  cp -R "$ROOT/Sources" "$ROOT"/*.sh "$TMP/tree/"
}

fresh
bash "$GUARD" "$TMP/tree" >/dev/null

plant() { # file, line
  fresh
  printf '%s\n' "$2" >> "$TMP/tree/$1"
  if bash "$GUARD" "$TMP/tree" >/dev/null 2>&1; then
    echo "FAIL: guard missed in $1: $2"; exit 1
  fi
}

plant Sources/AppDelegate.swift 'let s = NSAppleScript(source: "x")'
plant Sources/AppDelegate.swift 'AEDeterminePermissionToAutomateTarget(t, c, i, true)'
plant Sources/AppDelegate.swift 'let tap = CGEvent.tapCreate(tap: .cgSessionEventTap)'
plant Sources/AppDelegate.swift 'event.post(tap: .cghidEventTap)'
plant Sources/AppDelegate.swift 'let u = "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"'
plant Sources/AppDelegate.swift 'let u = "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"'
plant Sources/AppDelegate.swift 'let o = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]'
plant Sources/WindowContextReader.swift 'let o = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]'
plant Sources/PermissionOnboarding.swift '_ = AXIsProcessTrustedWithOptions(options)'
plant Sources/AppDelegate.swift 'let e = AXUIElementCreateApplication(pid)'
plant Sources/WindowContextReader.swift 'func ungated() { _ = AXUIElementCreateApplication(1) }'
plant Sources/Info.plist '<key>NSAppleEventsUsageDescription</key>'
plant Sources/Info.plist '<key>com.apple.security.automation.apple-events</key>'
plant install.sh 'osascript -e beep'
plant install.sh 'find "$HOME" -name TemkarKeys.app'
plant install.sh 'find "${HOME}/" -name TemkarKeys.app'
plant install.sh 'find ~/Documents -name TemkarKeys.app'
plant cleanup_duplicates.sh 'mdfind "kMDItemFSName == x"'
plant cleanup_duplicates.sh 'ROOTS+=("$HOME")'
plant cleanup_duplicates.sh '"$LSREGISTER" -kill -r'
plant install.sh 'tccutil reset All'
plant build.sh 'cat ~/Library/Messages/chat.db'

echo "PASS: TCC guard passes on the tree and catches planted violations"
