#!/bin/bash
A="$HOME/Library/Android/sdk/platform-tools/adb -s emulator-5554"
OUT=$HOME/emu_test/r7c/android_r8.txt; : > $OUT
P=com.aikeyboard.android
$A install -r /Users/ctemkar/.gemini/tasks/c_9edc15adfaf1f9ec/workspace/AIKeyboard/Android/app/build/outputs/apk/debug/app-debug.apk >/dev/null 2>&1
$A shell am force-stop $P; sleep 1
$A shell "run-as $P sh -c 'rm -f databases/history.db* shared_prefs/aikeyboard_autocorrect.xml; mkdir -p files; touch files/test_suggest_log'"
field() { $A shell uiautomator dump /sdcard/u.xml >/dev/null 2>&1; $A shell cat /sdcard/u.xml | tr '>' '\n' | grep 'EditText' | grep 'focused="true"' | grep -o ' text="[^"]*"' | head -1 | sed 's/^ text=//'; }
sug() { sleep 1.5; $A logcat -d -s 'TemkarKey:*' | grep SUGGEST | tail -1 | sed 's/.*SUGGEST //'; }
clear() { $A shell input tap 540 1767; sleep 0.4; $A shell input keyevent KEYCODE_MOVE_END; $A shell input keyevent $(for i in $(seq 1 70); do printf 'KEYCODE_DEL '; done); sleep 0.5; }
start() { $A shell am start -n $P/.MainActivity >/dev/null; sleep 2; $A shell ime set $P/.AIKeyboardService >/dev/null; sleep 1; $A shell input swipe 540 1500 540 500 300; sleep 1; $A shell input swipe 540 1300 540 300 300; sleep 1; $A shell input tap 540 1767; sleep 1; }   # 2nd swipe: page scrolls less when the keyboard is already up
case1() { clear; $A logcat -c; $A shell "input text \"$1\""; echo "CASE[$1] {$(sug)}" >> $OUT; }
start
clear; $A logcat -c; $A shell input tap 540 1767; echo "CASE[empty] {$(sug)}" >> $OUT
for s in th wh "Can%syou%sse" "I%slive%sin%s" "let%sme%s" "then%s" "colour%s" "quiet%s" xyzq "the%squ"; do case1 "$s"; done
for w in becasue adn thier acheive; do clear; $A shell input text "$w"; $A shell input keyevent KEYCODE_SPACE; sleep 1; echo "AUTOCORRECT[$w] -> $(field)" >> $OUT; done
clear; $A shell "input text \"Chetan\\'s%sNirun%scondo.\""; sleep 1
echo "typed1 field=$(field)" >> $OUT
for s in "Nir" "Chetan\\'s%s" "Chetan\\'s%sN"; do case1 "$s"; done
clear; $A shell "input text \"my%sWhatsApp%snumber%sis%s+84%s900%s000%s000.\""; sleep 1
echo "typed2 field=$(field)" >> $OUT
case1 "my%sWhatsApp"
$A shell input keyevent KEYCODE_TAB; sleep 1; echo "RECALL inserted field=$(field)" >> $OUT
for s in "Whats" "whatsapp%s" "Chetan\\'s%sNirun%s"; do case1 "$s"; done
echo "--- restart (force-stop, relaunch) ---" >> $OUT
$A shell am force-stop $P; sleep 1; start
for s in "Nir" "Whats" "Chetan\\'s%s" "my%sWhatsApp"; do case1 "$s"; done
clear
# ---- r8 e2e additions ----
echo "--- r8 ---" >> $OUT
$A shell am force-stop $P; sleep 1; start
$A shell am start -n $P/.MainActivity >/dev/null; sleep 2; $A shell uiautomator dump /sdcard/u.xml >/dev/null 2>&1
echo "APPVERSION $($A shell cat /sdcard/u.xml | grep -o 'text="TemkarKey v1\.[0-9]*"' | head -1)" >> $OUT
start
clear; $A logcat -c; $A shell input tap 540 1767; echo "CASE[empty2] {$(sug)}" >> $OUT
case1 "to%sdo%sit%squi"
$A shell input keyevent KEYCODE_TAB; sleep 1; echo "ACCEPT field=[$(field)]" >> $OUT
case1 "qui"
case1 "quicly"
clear; $A shell input text "quicly"; $A shell input keyevent KEYCODE_SPACE; sleep 1; echo "AUTOCORRECT[quicly] -> $(field)" >> $OUT
# ---- r9: phrases built from the word pills (pills + inserted text) ----
echo "--- r9 ---" >> $OUT
$A shell am force-stop $P; sleep 1; start
for s in quic tha beca Nir "my%sWhats"; do
  clear; $A logcat -c; $A shell "input text \"$s\""; echo "R9CASE[$s] {$(sug)}" >> $OUT
  if [ "$s" = "my%sWhats" ]; then M=recall; else M=ext; fi
  TP=$(python3 $HOME/emu_test/r7c/android_tapphrase.py $M); sleep 1
  echo "R9ACCEPT[$s] phrase=[$TP] field=[$(field)]" >> $OUT
done

# ---- r10: correction unlearn + context guesses ----
echo "--- r10 ---" >> $OUT
$A shell am force-stop $P; sleep 1; start
clear; $A shell "input text \"zorbix%scat%s\""; sleep 1.5
$A shell input keyevent $(for i in $(seq 1 11); do printf 'KEYCODE_DEL '; done); sleep 0.5
$A shell "input text \"zorbex%scat%s\""; sleep 1.5
echo "R10TYPED field=$(field)" >> $OUT
clear; $A logcat -c; $A shell "input text \"zor\""; echo "R10CASE[zor] {$(sug)}" >> $OUT
clear; $A logcat -c; $A shell "input text \"zorbex%s\""; echo "R10CASE[zorbex] {$(sug)}" >> $OUT
clear; $A logcat -c; $A shell "input text \"I%swill%scall%syou%s\""; echo "R10CASE[ctx] {$(sug)}" >> $OUT
clear; $A logcat -c; $A shell "input text \"Thank%syou%sso%smuch%sfor%s\""; echo "R10CASE[ctx2] {$(sug)}" >> $OUT

# ---- r11: auto-capital (taps the on-screen keys)
echo "--- r11 ---" >> $OUT
$A shell am force-stop $P; sleep 1; start
T=$HOME/emu_test/r7c/android_taptext.py
clear; python3 $T "hello"; sleep 1; echo "R11TYPED1 field=$(field)" >> $OUT
clear; python3 $T "hello. how are you"; sleep 1; echo "R11TYPED2 field=$(field)" >> $OUT
clear; python3 $T "hi there"; sleep 1; echo "R11TYPED3 field=$(field)" >> $OUT
clear; python3 $T "really? yes! ok"; sleep 1; echo "R11TYPED4 field=$(field)" >> $OUT
clear; $A logcat -c; python3 $T "qui"; echo "R11PILLS_START {$(sug)}" >> $OUT
clear; $A logcat -c; python3 $T "so it was qui"; echo "R11PILLS_MID {$(sug)}" >> $OUT

$A shell "run-as $P rm -f files/test_suggest_log"
cat $OUT
