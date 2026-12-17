#!/bin/bash
# Real end-to-end Mac test: drives the INSTALLED TemkarKey IME in TextEdit via System Events.
# SAFETY: every keystroke/key code goes through send_*, which first verifies that TextEdit is the
# frontmost app AND its front window is e2e.txt; otherwise the test aborts without typing anything.
D=$HOME/emu_test/r8mac; OUT=$D/e2e_result.txt; : > $OUT
FLAG="$HOME/Library/Application Support/AIKeyboard/candidate_dump.on"; DUMP=/tmp/aikeyboard_candidates.json
ASK() { perl -e 'alarm 30; exec @ARGV' osascript -e "$1" 2>&1; }
idle() { ioreg -c IOHIDSystem | awk '/HIDIdleTime/ {print int($NF/1000000000); exit}'; }
front() { ASK 'tell application "System Events" to get name of first process whose frontmost is true'; }
# The test document must be TextEdit's front document (the main window can be a different AX window index when a
# panel or popover is open, and its title can carry " — Edited"), so check the front document's file name.
frontwin() { ASK 'tell application "TextEdit" to get name of front document'; }
# Read the document text through TextEdit's own scripting (no AX window/scroll-area indexes to go stale).
doc() { local t; t="$(ASK 'tell application "TextEdit" to get text of front document')"; case "$t" in *"execution error"*|"") sleep 1; t="$(ASK 'tell application "TextEdit" to get text of front document')";; esac; printf '%s' "$t"; }
FAILS=0
LAST=0
# safe: TextEdit/e2e.txt is frontmost AND nobody but this script has touched the keyboard/mouse since our last send
# (HID idle time must be at least as long as the time since our last synthetic event, minus slack).
safe() {
  [ "$(front)" = "TextEdit" ] && case "$(frontwin)" in e2e.txt|e2e.txt*) ;; *) return 1;; esac
  if [ "$LAST" -gt 0 ]; then
    local el=$(( $(date +%s) - LAST )); local id=$(idle)
    [ $(( id + 2 )) -ge $el ] || { echo "user-active (idle $id s < $el s since our last key)" >> $OUT; return 1; }
  fi
  LAST=$(date +%s); return 0
}
abort() { echo "ABORT $1 (front=$(front))" >> $OUT; rm -f "$FLAG"; exit 4; }
send_text() { safe || abort "focus not TextEdit/e2e.txt"; ASK "tell application \"System Events\" to keystroke \"$1\"" >/dev/null; }
send_key() { safe || abort "focus not TextEdit/e2e.txt"; ASK "tell application \"System Events\" to key code $1" >/dev/null; }
send_cmd_a() { safe || abort "focus not TextEdit/e2e.txt"; ASK 'tell application "System Events" to keystroke "a" using command down' >/dev/null; }
send_optdown() { safe || abort "focus not TextEdit/e2e.txt"; ASK 'tell application "System Events" to key code 125 using option down' >/dev/null; sleep 0.3; }
send_down() { safe || abort "focus not TextEdit/e2e.txt"; ASK 'tell application "System Events" to key code 125' >/dev/null; sleep 0.4; }
KLOG=/tmp/aikeyboard_keys.log
clear_doc() { send_cmd_a; send_key 51; sleep 0.5; }
ALT="$HOME/Library/Application Support/AIKeyboard/candidates_e2e.json"
# R12: poll up to 12 s for the candidate dump (either path) instead of a single read after 4 s.
pills() { sleep 2; for i in 1 2 3 4 5 6 7 8 9 10; do
  for f in "$DUMP" "$ALT"; do
    if [ -s "$f" ]; then python3 -c "
import json,sys
try:
  d=json.load(open(sys.argv[1])); print(d.get('build','?')+'|'+'||'.join(d.get('pills',[])))
except Exception: print('')" "$f" | grep . && return
    fi
  done
  sleep 1
done; echo "NODUMP-DIAG flag=$([ -e "$FLAG" ] && echo y || echo n) tmp=$([ -e "$DUMP" ] && echo y || echo n) alt=$([ -e "$ALT" ] && echo y || echo n) front=$(front)" >> $OUT; echo 'NODUMP|'; }
rmdump() { rm -f "$DUMP" "$ALT"; }
[ "$(idle)" -ge 45 ] || { echo "ABORT user active (idle $(idle)s)" >> $OUT; exit 3; }
: > $D/e2e.txt; open -a TextEdit $D/e2e.txt; sleep 2; ASK 'tell application "TextEdit" to activate' >/dev/null; sleep 1.5
safe || abort "TextEdit did not come to front"
touch "$FLAG"; rmdump
echo "installed build: $(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$HOME/Library/Input Methods/AIKeyboard.app/Contents/Info.plist")" >> $OUT
clear_doc; send_text "to do it qui"; P=$(pills); echo "CASE[to do it qui] pills=$P doc=[$(doc)]" >> $OUT
python3 - "$P" >> $OUT <<'PY'
import sys
b,_,pl=sys.argv[1].partition('|'); pills=[p for p in pl.split('||') if p]
low=[p.lower() for p in pills]
bad=[p for p in pills if 'quicly' in p.lower().split() or 'qui' in p.lower().split()]
print(("PASS" if pills and len(low)==len(set(low)) and not bad else "FAIL")+" pills-complete-no-dupes :: "+str(pills)+" bad="+str(bad))
print(("PASS" if b.isdigit() and len(b)==12 else "FAIL")+" version-in-ime :: build="+b)
PY
rmdump; send_key 48; sleep 1.5; T="$(doc)"; echo "TAB-ACCEPT doc=[$T]" >> $OUT
python3 - "$T" >> $OUT <<'PY'
import sys
t=sys.argv[1]; ok=t.lower().startswith("to do it ") and t.endswith(" ") and not t.endswith("  ") and len(t.split())>=4
print(("PASS" if ok else "FAIL")+" tab-accept-one-trailing-space :: ["+t+"]")
PY
clear_doc; send_text "quicly"; send_text " "; sleep 2; T="$(doc)"; echo "AUTOCORRECT doc=[$T]" >> $OUT
python3 - "$T" >> $OUT <<'PY'
import sys
t=sys.argv[1]; print(("PASS" if t.lower()=="quickly " else "FAIL")+" autocorrect-quicly :: ["+t+"]")
PY
clear_doc; send_text "my WhatsApp number is +84 900 000 000"; send_key 36; sleep 1.5
clear_doc; rmdump; send_text "my WhatsApp"; P=$(pills); echo "CASE[my WhatsApp] pills=$P" >> $OUT
rmdump; send_key 48; sleep 1.5; T="$(doc)"; echo "RECALL doc=[$T]" >> $OUT
python3 - "$T" "$P" >> $OUT <<'PY'
import sys
t=sys.argv[1]; want="my whatsapp number is +84 900 000 000"
print(("PASS" if t.strip().lower()==want and not t.endswith("  ") else "FAIL")+" recall-tab :: ["+t+"] pills="+sys.argv[2])
PY
# ---- R9: phrases built from the word pills: type, step to the first extension phrase (Option+Down), Tab; check pills + inserted text
for W in quic tha beca; do
  clear_doc; rmdump; send_text "$W"; P=$(pills)
  KP=$(python3 - "$P" "$W" <<'PY'
import sys
b,_,pl=sys.argv[1].partition('|'); pills=[p for p in pl.split('||') if p]
words=[p.lower() for p in pills if ' ' not in p]
low=[p.lower() for p in pills]
for i,p in enumerate(pills):
    if ' ' in p and not p.startswith('ⓘ') and p.split(' ')[0].lower() in words:
        print(str(i)+'|'+p+'|'+('dupes' if len(low)!=len(set(low)) else 'ok')); break
else: print('-1||none')
PY
)
  K=${KP%%|*}; REST=${KP#*|}; PH=${REST%%|*}; DU=${REST##*|}
  echo "R9CASE[$W] pills=$P pick=$KP" >> $OUT
  if [ "$K" = "-1" ]; then echo "FAIL r9-ext-phrase-$W :: no extension phrase in pills=$P" >> $OUT; continue; fi
  [ "$DU" = "ok" ] && echo "PASS r9-pills-nodupes-$W :: $P" >> $OUT || echo "FAIL r9-pills-nodupes-$W :: $P" >> $OUT
  rmdump; rm -f /tmp/aikeyboard_pick; : > $KLOG
  # Synthetic Down/Option+Down never reaches an IMK; write the 0-based index for Tab to accept.
  echo "$K" > /tmp/aikeyboard_pick
  send_key 48; sleep 1.5; T="$(doc)"
  echo "R9KEYS[$W] pick=$K keys=$(tr '\n' ';' < $KLOG | cut -c1-400)" >> $OUT
  python3 - "$T" "$PH" "$W" >> $OUT <<'PY'
import sys
t,ph,w=sys.argv[1:4]
ok = t.lower()==(ph+' ').lower() and not t.endswith('  ') and (w+w) not in t.lower()
print(("PASS" if ok else "FAIL")+" r9-insert-"+w+" :: ["+t+"] wanted ["+ph+" ]")
PY
done
# INFO (not counted): Option+Down once, then Tab
clear_doc; rmdump; send_text "quic"; P=$(pills); : > $KLOG; send_optdown; send_key 48; sleep 1.5
echo "INFO optdown-tab pills=$P doc=[$(doc)] keys=$(tr '\n' ';' < $KLOG | cut -c1-300)" >> $OUT
# ---- R11: auto-capital at the start of a field / after ". "
clear_doc; send_text "hello. how are you"; sleep 1.5; T="$(doc)"; echo "R11CAP doc=[$T]" >> $OUT
[ "$T" = "Hello. How are you" ] && echo "PASS r11-auto-capital :: [$T]" >> $OUT || echo "FAIL r11-auto-capital :: [$T]" >> $OUT
# ---- R10: the bar shows several pills built from the words already typed (context guesses + phrases) ----
for S in "I will call you " "Thank you so much for " "Can you send me the "; do
  clear_doc; rmdump; send_text "$S"; P=$(pills)
  TAG=$(echo "$S" | tr -cd 'a-zA-Z' | cut -c1-12)
  screencapture -x -R0,0,1600,1000 "$D/r10_bar_$TAG.png" 2>/dev/null
  AXP=$(ASK 'tell application "System Events" to get value of every static text of every window of (every process whose name contains "AIKeyboard")' | tr '\n' ' ' | cut -c1-300)
  echo "R10CASE[$S] pills=$P ax=[$AXP] shot=r10_bar_$TAG.png" >> $OUT
  python3 - "$P" "$S" >> $OUT <<'PY'
import sys
b,_,pl=sys.argv[1].partition('|'); pills=[p for p in pl.split('||') if p]; s=sys.argv[2]
words=[p for p in pills if ' ' not in p]; phrases=[p for p in pills if ' ' in p and not p.startswith('ⓘ')]
low=[p.lower() for p in pills]; last=s.split()[-1].lower()
odd=[p for p in phrases if p.lower() in ('that you','and the','and i','i live in a lot','the delay checking now','me know if you','the same time','same time')]
ok=len(pills)>=5 and len(words)>=3 and (len(phrases)>=1 or len(words)>=5) and len(low)==len(set(low)) and last not in [w.lower() for w in words] and not odd
print(("PASS" if ok else "FAIL")+" r10-context-bar ["+s+"] :: words="+str(words)+" phrases="+str(phrases))
PY
done
# ---- R10: correcting a word unlearns the wrong one ("zorbix cat " -> back up -> "zorbex cat ")
clear_doc; send_text "zorbix cat "; sleep 1.2
# Delete one char at a time with a short pause (burst deletes are dropped under IMK).
for i in $(seq 1 11); do send_key 51; sleep 0.12; done; sleep 0.4
T0="$(doc)"; echo "R10CLEARED doc=[$T0]" >> $OUT
[ -z "$(echo "$T0" | tr -d '[:space:]')" ] || { echo "FAIL r10-typed-corrected :: not cleared [$T0]" >> $OUT; }
send_text "zorbex cat "; sleep 1.5; T="$(doc)"; echo "R10TYPED doc=[$T]" >> $OUT
[ "$(echo "$T" | tr 'A-Z' 'a-z')" = "zorbex cat " ] && echo "PASS r10-typed-corrected :: [$T]" >> $OUT || echo "FAIL r10-typed-corrected :: [$T]" >> $OUT
clear_doc; rmdump; send_text "zor"; P=$(pills); echo "R10CASE[zor] pills=$P" >> $OUT
python3 - "$P" >> $OUT <<'PY'
import sys
b,_,pl=sys.argv[1].partition('|'); pills=[p for p in pl.split('||') if p]
ok=not any('zorbix' in p.lower() for p in pills) and any(p.lower()=='zorbex' for p in pills)
print(("PASS" if ok else "FAIL")+" r10-unlearned-zorbix :: "+str(pills))
PY
clear_doc; rmdump; send_text "zorbex "; P=$(pills); echo "R10CASE[zorbex ] pills=$P" >> $OUT
python3 - "$P" >> $OUT <<'PY'
import sys
b,_,pl=sys.argv[1].partition('|'); pills=[p for p in pl.split('||') if p]
print(("PASS" if any(p.lower()=='cat' or p.lower().startswith('cat ') for p in pills) else "FAIL")+" r10-relearned-zorbex-cat :: "+str(pills))
PY
# ---- 1.2 his-latest: what he typed a moment ago (any app) drives the next suggestions; collocations
clear_doc; send_text "My colleague uploaded the APK to the internal test on the Play store"; send_key 36; sleep 1.5
clear_doc; rmdump; send_text "send the app to "; P=$(pills); echo "HL-CASE[send the app to ] pills=$P" >> $OUT
python3 - "$P" >> $OUT <<'PY'
import sys
b,_,pl=sys.argv[1].partition('|'); pills=[p.lower() for p in pl.split('||') if p]
print(("PASS" if any('play store' in p or 'internal test' in p for p in pills) else "FAIL")+" his-latest-recent-topic-phrase :: "+str(pills))
PY
clear_doc; rmdump; send_text "my colleague has the A"; P=$(pills); echo "HL-CASE[A] pills=$P doc=[$(doc)]" >> $OUT
python3 - "$P" >> $OUT <<'PY'
import sys
b,_,pl=sys.argv[1].partition('|'); pills=[p for p in pl.split('||') if p]
words=[p for p in pills if ' ' not in p]
print(("PASS" if 'apk' in [w.lower() for w in words[:3]] else "FAIL")+" his-latest-recent-word-APK :: "+str(pills))
PY
clear_doc; rmdump; send_text "by the "; P=$(pills)
python3 - "$P" >> $OUT <<'PY'
import sys
b,_,pl=sys.argv[1].partition('|'); pills=[p for p in pl.split('||') if p]
words=[p.lower() for p in pills if ' ' not in p]
print(("PASS" if 'way' in words[:3] else "FAIL")+" his-latest-by-the-way :: "+str(pills))
PY
clear_doc; rmdump; send_text "and it "; P=$(pills)
python3 - "$P" >> $OUT <<'PY'
import sys
b,_,pl=sys.argv[1].partition('|'); pills=[p for p in pl.split('||') if p]
words=[p.lower() for p in pills if ' ' not in p]
print(("PASS" if 'worked' in words[:3] else "FAIL")+" his-latest-and-it-worked :: "+str(pills))
PY
clear_doc; rmdump; send_text "I hope you "; P=$(pills)
python3 - "$P" >> $OUT <<'PY'
import sys
b,_,pl=sys.argv[1].partition('|'); pills=[p for p in pl.split('||') if p]
words=[p.lower() for p in pills if ' ' not in p]
print(("PASS" if 'are' in words[:3] else "FAIL")+" his-latest-i-hope-you-are :: "+str(pills))
PY
# ---- 1.5: nearby-key slips + phrases extend the suggested words ----
for TC in "This%could%be%the%gjr|the" "I%will%cakk|call"; do
  T=${TC%%|*}; W=${TC##*|}; TX=$(echo "$T" | tr '%' ' ')
  clear_doc; rmdump; send_text "$TX"; P=$(pills); echo "V15NB[$TX] pills=$P" >> $OUT
  python3 - "$P" "$W" "$TX" >> $OUT <<'PY'
import sys
b,_,pl=sys.argv[1].partition('|'); pills=[p for p in pl.split('||') if p]
words=[p.lower() for p in pills if ' ' not in p]
print(("PASS" if sys.argv[2] in words[:3] else "FAIL")+" v15-nb-typo ["+sys.argv[3]+"] want "+sys.argv[2]+" :: "+str(pills))
PY
done
clear_doc; rmdump; send_text "what os"; P=$(pills); echo "V15NB[what os] pills=$P" >> $OUT
python3 - "$P" >> $OUT <<'PY'
import sys
b,_,pl=sys.argv[1].partition('|'); pills=[p for p in pl.split('||') if p]
words=[p.lower() for p in pills if ' ' not in p]
print(("PASS" if 'is' in words[:3] else "FAIL")+" v15-nb-typo [what os] want is in top 3 :: "+str(pills))
PY
clear_doc; rmdump; send_text "bi"; P=$(pills); echo "V15NB[bi] pills=$P" >> $OUT
python3 - "$P" >> $OUT <<'PY'
import sys
b,_,pl=sys.argv[1].partition('|'); pills=[p for p in pl.split('||') if p]
words=[p.lower() for p in pills if ' ' not in p]
print(("PASS" if words[:3] and all(w.startswith('bi') for w in words[:3]) else "FAIL")+" v15-nb-keeps-common-completions [bi] :: "+str(pills))
PY
for TX in "send the app to " "I hope you " "send the app t" "quic"; do
  clear_doc; rmdump; send_text "$TX"; P=$(pills); echo "V15PH[$TX] pills=$P" >> $OUT
  python3 - "$P" "$TX" >> $OUT <<'PY'
import sys
b,_,pl=sys.argv[1].partition('|'); pills=[p for p in pl.split('||') if p]
words=[p.lower().strip('.,!?') for p in pills if ' ' not in p and not p.startswith('ⓘ')]
ph=[p for p in pills if ' ' in p and not p.startswith('ⓘ')]
top3=words[:3]
linked=[p for p in ph if p.split(' ')[0].lower().strip('.,!?') in top3]
whole=[p for p in ph if len(p.split(' '))>=5]
print(("PASS" if ph and (linked or whole) else "FAIL")+" v15-phrase-extends-words ["+sys.argv[2]+"] :: "+str(pills))
PY
done
# ---- 1.6: no vulgar dictionary words; "qui" follows what he typed (same as Android) ----
clear_doc; rmdump; send_text "bi"; P=$(pills); echo "V16[bi] pills=$P" >> $OUT
python3 - "$P" >> $OUT <<'PY'
import sys
b,_,pl=sys.argv[1].partition('|'); pills=[p for p in pl.split('||') if p]
bad=[p for p in pills if any(w.strip('.,!?').lower() in ('bitch','bitches','bitchy','fuck','shit','cunt','dick','cock','pussy','asshole','bastard','slut','whore') for w in p.split())]
print(("PASS" if pills and not bad else "FAIL")+" v16-no-vulgar [bi] :: "+str(pills))
PY
clear_doc; send_text "It was quiet. So quiet. "; sleep 2
clear_doc; rmdump; send_text "to do it qui"; P=$(pills); echo "V16[to do it qui after quiet] pills=$P" >> $OUT
python3 - "$P" >> $OUT <<'PY'
import sys
b,_,pl=sys.argv[1].partition('|'); pills=[p for p in pl.split('||') if p]
words=[p.lower() for p in pills if ' ' not in p]
print(("PASS" if words[:1]==['quiet'] else "FAIL")+" v16-qui-follows-his-usage :: "+str(pills))
PY
rmdump; send_key 48; sleep 1.5; T="$(doc)"; echo "V16 TAB doc=[$T]" >> $OUT
python3 - "$T" >> $OUT <<'PY'
import sys
t=sys.argv[1]
print(("PASS" if t=="To do it quiet " else "FAIL")+" v16-tab-accepts-his-word :: ["+t+"]")
PY
# ---- 1.7: reply phrases answer the other persons latest message (sandbox e2e_incoming.txt) ----
SB="$HOME/Library/Application Support/AIKeyboard"
printf "%s\n" "Can you send me the APK tonight?" > "$SB/e2e_incoming.txt"
clear_doc; rmdump; sleep 0.8; send_key 48; P=$(pills); echo "V17REPLY[apk] pills=$P" >> $OUT
python3 - "$P" >> $OUT <<'PY'
import sys
b,_,pl=sys.argv[1].partition("|"); pills=[p for p in pl.split("||") if p]
ph=[p.lower() for p in pills]
ok=any(("apk" in p and "send" in p) for p in ph)
print(("PASS" if ok else "FAIL")+" v17-reply-apk :: "+str(pills))
PY
printf "%s\n" "How was your trip?" > "$SB/e2e_incoming.txt"
clear_doc; rmdump; sleep 0.8; send_key 48; P=$(pills); echo "V17REPLY[trip] pills=$P" >> $OUT
python3 - "$P" >> $OUT <<'PY'
import sys
b,_,pl=sys.argv[1].partition("|"); pills=[p for p in pl.split("||") if p]
ph=" ".join(p.lower() for p in pills)
ok=("trip" in ph and ("great" in ph or "good" in ph or "thanks" in ph)) or "really good" in ph
print(("PASS" if ok else "FAIL")+" v17-reply-trip :: "+str(pills))
PY
printf "%s\n" "Are you free for a call at 5?" > "$SB/e2e_incoming.txt"
clear_doc; rmdump; sleep 0.8; send_key 48; P=$(pills); echo "V17REPLY[call5] pills=$P" >> $OUT
python3 - "$P" >> $OUT <<'PY'
import sys
b,_,pl=sys.argv[1].partition("|"); pills=[p for p in pl.split("||") if p]
ph=" ".join(p.lower() for p in pills)
ok=("5" in ph and ("works" in ph or "free" in ph or "cant" in ph.replace(chr(39),"") or "later" in ph))
print(("PASS" if ok else "FAIL")+" v17-reply-call5 :: "+str(pills))
PY
rm -f "$SB/e2e_incoming.txt"
# Spotlight runs last: a stray Cmd+Space must not disturb the other checks.
# ---- 1.2: Spotlight suggests apps ranked by use (not English words). Types ONLY while Spotlight is frontmost and the user is idle.
SPQ=""; SPTOP=""
read SPQ SPTOP < <(python3 - <<'PY'
import os,subprocess,datetime
home=os.path.expanduser('~'); best=None
for root in ['/Applications','/System/Applications',home+'/Applications']:
    try: items=os.listdir(root)
    except Exception: continue
    for it in items:
        if not it.endswith('.app'): continue
        p=root+'/'+it
        try: n=subprocess.run(['mdls','-raw','-name','kMDItemUseCount',p],capture_output=True,text=True,timeout=10).stdout.strip()
        except Exception: continue
        c=int(n) if n.isdigit() else 0
        name=it[:-4]
        if len(name)>=3 and name.replace(' ','').isalpha() and (best is None or c>best[0]): best=(c,name)
if best: print(best[1][:2].lower(), best[1].replace(' ','_'))
else: print('- -')
PY
)
SPTOP=$(echo "$SPTOP" | tr '_' ' ')
echo "SPOTLIGHT plan: type [$SPQ] expecting top app [$SPTOP]" >> $OUT
safe_sp() {
  [ "$(front)" = "Spotlight" ] || return 1
  local el=$(( $(date +%s) - LAST )); local id=$(idle)
  [ $(( id + 2 )) -ge $el ] || { echo "user-active in spotlight (idle $id s < $el s)" >> $OUT; return 1; }
  LAST=$(date +%s); return 0
}
if [ "$SPQ" = "-" ]; then echo "SKIP spotlight-apps :: no scored app found" >> $OUT
else
  safe || abort "focus not TextEdit/e2e.txt before opening Spotlight"
  ASK 'tell application "System Events" to keystroke " " using command down' >/dev/null; sleep 1.8
  if [ "$(front)" != "Spotlight" ]; then
    # second try with the key code (some setups ignore the synthetic keystroke); his shortcuts are never changed
    safe && ASK 'tell application "System Events" to key code 49 using command down' >/dev/null; sleep 1.8
  fi
  if [ "$(front)" != "Spotlight" ]; then
    # Harness limit: the synthetic Cmd+Space does not reach Spotlight here. Reported as SKIP (not a keyboard
    # failure) so the summary stays honest; nothing was typed.
    echo "SKIP spotlight-apps :: Cmd+Space from the test did not open Spotlight (front=$(front)); Spotlight app suggestions untested on Mac" >> $OUT
    ASK 'tell application "TextEdit" to activate' >/dev/null; sleep 1
  else
    rmdump; : > $KLOG
    safe_sp && ASK "tell application \"System Events\" to keystroke \"$SPQ\"" >/dev/null
    P=$(pills); echo "SPOTLIGHT pills=$P" >> $OUT
    python3 - "$P" "$SPQ" "$SPTOP" >> $OUT <<'PY'
import sys,os
b,_,pl=sys.argv[1].partition('|'); pills=[p for p in pl.split('||') if p]; q=sys.argv[2]; top=sys.argv[3]
apps=set()
home=os.path.expanduser('~')
for root in ['/Applications','/System/Applications',home+'/Applications','/Applications/Utilities','/System/Applications/Utilities']:
    try: apps|={i[:-4].lower() for i in os.listdir(root) if i.endswith('.app')}
    except Exception: pass
real=[p for p in pills if not p.startswith('ⓘ')]
allapps=bool(real) and all(p.lower() in apps for p in real)
print(("PASS" if allapps else "FAIL")+" spotlight-pills-are-apps :: "+str(pills))
print(("PASS" if top.lower() in [p.lower() for p in real[:3]] else "FAIL")+" spotlight-top-used-app-ranked :: want "+top+" in first 3 of "+str(real))
PY
    grep -q "search-apps" $KLOG && echo "PASS spotlight-client-recognised :: key log has search-apps" >> $OUT || echo "FAIL spotlight-client-recognised :: no search-apps in key log" >> $OUT
    # accept the first suggestion through the test pick hook, no trailing space expected
    echo 0 > /tmp/aikeyboard_pick
    safe_sp && ASK 'tell application "System Events" to key code 48' >/dev/null; sleep 1.2
    grep -q "accepted search app" $KLOG && echo "PASS spotlight-accept :: accepted via IME" >> $OUT || echo "FAIL spotlight-accept :: not accepted ($(tail -2 $KLOG | tr '\n' ' '))" >> $OUT
    rm -f /tmp/aikeyboard_pick
    # leave Spotlight clean: select all, delete, Escape
    safe_sp && ASK 'tell application "System Events" to keystroke "a" using command down' >/dev/null
    safe_sp && ASK 'tell application "System Events" to key code 51' >/dev/null
    safe_sp && ASK 'tell application "System Events" to key code 53' >/dev/null
    sleep 1; [ "$(front)" = "Spotlight" ] && ASK 'tell application "System Events" to key code 53' >/dev/null
    ASK 'tell application "TextEdit" to activate' >/dev/null; sleep 1
  fi
fi
touch "$FLAG"
clear_doc; rm -f "$FLAG"
FAILS=$(grep -c '^FAIL' $OUT)
echo "E2E-SUMMARY fails=$FAILS" >> $OUT

