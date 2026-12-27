#!/bin/bash
# 1.2 Android e2e: app suggestions in a search box (IME action Search) on the emulator. Reads suggestions from logcat (debug build, test flag).
A="$HOME/Library/Android/sdk/platform-tools/adb -s emulator-5554"; P=com.temkarkeys.android; C=com.aikeyboard.android
OUT=${OUT:-$HOME/emu_test/r13_android_search.txt}; : > $OUT
APK=$(dirname "$0")/../../Android/app/build/outputs/apk/debug/app-debug.apk
$A install -r $APK >/dev/null 2>&1
$A shell am force-stop $P; sleep 1
$A shell "run-as $P sh -c 'rm -f shared_prefs/aikeyboard_search.xml; mkdir -p files; touch files/test_suggest_log'"
$A shell ime enable $P/$C.AIKeyboardService >/dev/null; $A shell ime set $P/$C.AIKeyboardService > /tmp/imeset.txt; sleep 1
sug() { sleep 1.8; $A logcat -d -s 'TemkarKeys:*' | grep SUGGEST | tail -1 | sed 's/.*SUGGEST //'; }
dump() { $A shell uiautomator dump /sdcard/u.xml >/dev/null 2>&1; $A shell cat /sdcard/u.xml | tr '>' '\n' | grep 'searchField'; }
field() { dump | grep -o ' text="[^"]*"' | head -1 | sed 's/^ text="//; s/"$//'; }
focus() { dump | grep -o 'bounds="[^"]*"' | head -1 | python3 -c "
import re,sys
m=re.findall(r'\d+',sys.stdin.read())
print((int(m[0])+int(m[2]))//2, (int(m[1])+int(m[3]))//2) if len(m)==4 else print('540 400')" | xargs $A shell input tap; sleep 1.2; }
clr() { $A shell input keyevent KEYCODE_MOVE_END; $A shell input keyevent $(for i in $(seq 1 30); do printf 'KEYCODE_DEL '; done); sleep 0.6; }
chk() { if [ "$2" = "1" ]; then echo "PASS $1 :: $3" >> $OUT; else echo "FAIL $1 :: $3" >> $OUT; fi; }
$A shell input keyevent KEYCODE_HOME; $A shell am force-stop $P; sleep 1; $A shell ime set $P/$C.AIKeyboardService >/dev/null; sleep 1; $A shell am start -n $P/$C.SearchTestActivity >/dev/null; sleep 2; focus
$A logcat -c; clr; $A shell input text "s"; S=$(sug); echo "CASE[s] {$S}" >> $OUT
case "$S" in *"Settings"*apps=1) chk android-search-apps-for-s 1 "$S";; *) chk android-search-apps-for-s 0 "$S";; esac
$A logcat -c; clr; $A shell input text "ph"; S=$(sug); echo "CASE[ph] {$S}" >> $OUT
case "$S" in "words=[Photos, Phone] phrases=[] apps=1") chk android-search-ph-order 1 "$S";; *) chk android-search-ph-order 0 "$S";; esac
# pick the second pill (Phone): it must be inserted without a trailing space and rank first next time
$A shell input tap 296 1720; sleep 1; F=$(field); echo "PICKED field=[$F]" >> $OUT
[ "$F" = "Phone" ] && chk android-search-accept-no-trailing-space 1 "[$F]" || chk android-search-accept-no-trailing-space 0 "[$F]"
$A logcat -c; clr; $A shell input text "ph"; S=$(sug); echo "CASE[ph again] {$S}" >> $OUT
case "$S" in "words=[Phone, Photos]"*apps=1) chk android-search-learns-pick 1 "$S";; *) chk android-search-learns-pick 0 "$S";; esac
$A logcat -c; clr; $A shell input text "zzq"; S=$(sug); echo "CASE[zzq] {$S}" >> $OUT
case "$S" in *apps=1*) chk android-search-nomatch-falls-back 0 "$S";; "") chk android-search-nomatch-falls-back 0 "no log";; *) chk android-search-nomatch-falls-back 1 "$S";; esac
# a normal text field (the app's own page) must not show app names
$A shell am start -n $P/$C.MainActivity >/dev/null; sleep 1.5; $A shell input swipe 540 1500 540 500 300; sleep 1; $A shell input tap 540 1767; sleep 1
$A logcat -c; $A shell input text "ph"; S=$(sug); echo "CASE[normal ph] {$S}" >> $OUT
case "$S" in *apps=1*) chk android-normal-field-no-apps 0 "$S";; "") chk android-normal-field-no-apps 0 "no log";; *) chk android-normal-field-no-apps 1 "$S";; esac
clr
echo "E2E-SUMMARY fails=$(grep -c '^FAIL' $OUT)" >> $OUT
cat $OUT
