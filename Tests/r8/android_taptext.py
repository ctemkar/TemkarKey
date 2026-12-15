#!/usr/bin/env python3
# Taps the TemkarKey on-screen keys (1080x2400 emulator, standard size) to type text: letters, space, and . ? ! , via the 123 layer.
import subprocess, os, sys, time
ADB=os.path.expanduser('~/Library/Android/sdk/platform-tools/adb')+' -s emulator-5554'
def tap(x,y): subprocess.run(ADB+' shell input tap %d %d'%(x,y),shell=True); time.sleep(0.35)
rows=[('qwertyuiop',61,106,1825),('asdfghjkl',105,108,1952),('zxcvbnm',208,110,2078)]
pos={}
for letters,x0,dx,y in rows:
    for i,ch in enumerate(letters): pos[ch]=(x0+dx*i,y)
SPACE=(562,2205); NUM=(89,2203); SYM={'.':(258,2078),',':(398,2078),'?':(539,2078),'!':(672,2078)}
for ch in sys.argv[1]:
    if ch==' ': tap(*SPACE)
    elif ch in SYM: tap(*NUM); tap(*SYM[ch]); tap(*NUM)
    else: tap(*pos[ch.lower()])
