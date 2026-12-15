#!/bin/bash
# Waits until the Mac is unlocked and idle, then installs the latest CANDIDATE Mac IME build (copied there only after a
# complete build), runs the TextEdit e2e (which types only when TextEdit/e2e.txt is frontmost), keeps it only if it
# passes, otherwise restores the previously installed IME. Retries a failed candidate only when a newer one appears.
D=$HOME/emu_test/r8mac; LOG=$D/watch.log; IME="$HOME/Library/Input Methods/AIKeyboard.app"; CAND=$D/candidate/AIKeyboard.app
echo "$(date) watcher v5 started (until 08:00)" >> $LOG
END=$(date -j -f "%Y-%m-%d %H:%M" "2026-12-16 08:00" +%s)
TRIED=""
while [ $(date +%s) -lt $END ]; do
  STAMP=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$CAND/Contents/Info.plist" 2>/dev/null)
  LOCKED=$(ioreg -n Root -d1 -a | plutil -p - 2>/dev/null | grep -c ScreenIsLocked)
  IDLE=$(ioreg -c IOHIDSystem | awk '/HIDIdleTime/ {print int($NF/1000000000); exit}')
  if [ -n "$STAMP" ] && [ "$STAMP" != "$TRIED" ] && [ "$LOCKED" = "0" ] && [ "$IDLE" -ge 60 ] && ! pgrep -f "xcodebuild test" >/dev/null; then
    TRIED=$STAMP
    echo "$(date) unlocked+idle ($IDLE s): trying candidate $STAMP" >> $LOG
    rsync -a --delete "$IME/" $D/AIKeyboard.app.bak/
    rsync -a --delete "$CAND/" "$IME/"; xattr -dr com.apple.quarantine "$IME" 2>/dev/null
    SB="$HOME/Library/Application Support/AIKeyboard"; rm -f "$SB"/history_e2e.sqlite*; touch "$SB/e2e_sandbox.on"   # test text goes to a throwaway DB
    pkill -9 -f "AIKeyboard.app/Contents/MacOS/AIKeyboard" 2>/dev/null; sleep 2
    $D/tis com.local.inputmethod.AIKeyboard.en >> $LOG 2>&1; sleep 3
    bash $D/e2e_mac.sh
    rm -f "$HOME/Library/Application Support/AIKeyboard/e2e_sandbox.on"; pkill -9 -f "AIKeyboard.app/Contents/MacOS/AIKeyboard" 2>/dev/null; sleep 2   # back to his real DB
    if grep -q "E2E-SUMMARY fails=0" $D/e2e_result.txt && ! grep -q ABORT $D/e2e_result.txt; then
      echo "$(date) E2E PASS: Mac IME $STAMP kept" >> $LOG; cp $D/e2e_result.txt $D/e2e_result_PASS_$STAMP.txt
      continue
    fi
    echo "$(date) E2E did not pass for $STAMP; restoring previous IME" >> $LOG
    cp $D/e2e_result.txt $D/e2e_result_FAIL_$STAMP.txt
    rsync -a --delete $D/AIKeyboard.app.bak/ "$IME/"
    pkill -9 -f "AIKeyboard.app/Contents/MacOS/AIKeyboard" 2>/dev/null; sleep 2
    $D/tis com.local.inputmethod.AIKeyboard.en >> $LOG 2>&1
  fi
  sleep 30
done
echo "$(date) watcher ended (deadline)" >> $LOG

