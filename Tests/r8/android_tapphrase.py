#!/usr/bin/env python3
# Taps the first phrase pill (2+ words, first word is one of the shown word pills; or the recalled sentence when asked)
# and prints the tapped phrase. Reads the last SUGGEST line from logcat and the pill bounds from uiautomator.
import subprocess, re, sys, os
ADB=os.path.expanduser('~/Library/Android/sdk/platform-tools/adb')+' -s emulator-5554'
def run(c): return subprocess.run(ADB+' '+c,shell=True,capture_output=True,text=True).stdout
recall = len(sys.argv)>1 and sys.argv[1]=='recall'
log=[l for l in run("logcat -d -s 'TemkarKey:*'").splitlines() if 'SUGGEST' in l]
m=re.search(r'words=\[(.*?)\] phrases=\[(.*?)\]$', log[-1]) if log else None
if not m: print('NOLOG'); sys.exit(0)
words=[w.strip() for w in m.group(1).split(',') if w.strip()]
parts=[p.strip() for p in m.group(2).split(', ') if p.strip()]
phrases=[]; carry=''
for p in parts:
    p=(carry+', '+p) if carry else p
    if ' ' not in p: carry=p; continue
    carry=''; phrases.append(p)
pick=None
for p in phrases:
    if p.startswith('ⓘ') or ' ' not in p: continue
    if recall and p.lower().startswith('my whatsapp number'): pick=p; break
    if not recall and p.split(' ')[0].lower() in [w.lower() for w in words]: pick=p; break
if not pick: print('NOPHRASE'); sys.exit(0)
# The IME window is not in the uiautomator dump: tap by the pill layout (row y ~1719, width ~ 16.2*chars+48 at 1024px scale, 15px gaps).
SC=1080/1024.0; x=9.0; y=1719
for p in phrases:
    w=16.2*len(p)+48
    if p==pick:
        run('shell input tap %d %d'%(int((x+w/2)*SC), y)); print(pick); sys.exit(0)
    x+=w+15
print('NOTFOUND:'+pick)
