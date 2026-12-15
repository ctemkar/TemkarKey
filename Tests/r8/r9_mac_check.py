#!/usr/bin/env python3
# Round 9 Mac harness check: pills from the real engine + insertion via the real CandidateAcceptance.plan.
import subprocess, os, re, json, sys
H=os.path.expanduser('~/emu_test/r7c'); ACC=os.path.expanduser('~/emu_test/r8mac/acc/acc')
env=dict(os.environ, AIKEYBOARD_RESOURCES_DIR=os.path.expanduser('~/emu_test/r7b'), HPDB='/tmp/hp_r9chk.sqlite', LEARN="Chetan's Nirun condo|my WhatsApp number is +84 900 000 000")
if os.path.exists('/tmp/hp_r9chk.sqlite'): os.remove('/tmp/hp_r9chk.sqlite')
cases=["quic","tha","beca","Nir","my Whats","to do it qui","I live in ","quiet "]
out=subprocess.run([H+'/hp9']+cases,env=env,capture_output=True,text=True,timeout=120).stdout
fails=0
def chk(name,ok,detail):
    global fails
    if not ok: fails+=1
    print(("PASS " if ok else "FAIL ")+name+" :: "+detail)
ins=[]
res={}
for line in out.splitlines():
    m=re.match(r'^\[(.*)\] -> (\[.*\])$',line)
    if not m: continue
    s=m.group(1); pills=json.loads(m.group(2).replace("\\'","'"))
    res[s]=pills
for s in cases:
    pills=res.get(s,[]); words=[p for p in pills if ' ' not in p]; phrases=[p for p in pills if ' ' in p]
    low=[p.lower() for p in pills]
    lastw=s.split(' ')[-1] if not s.endswith(' ') else ''
    ext=[p for p in phrases if p.split(' ')[0].lower() in [w.lower() for w in words]]
    chk('pills-'+s, bool(pills) and len(low)==len(set(low)), ' | '.join(pills))
    if s not in ('my Whats',): chk('ext-phrase-'+s, len(ext)>=1, 'ext='+str(ext))
    else: chk('recall-first-'+s, phrases and phrases[0].lower().startswith('my whatsapp number'), str(phrases[:2]))
    for p in ext: ins.append((s,lastw,p))
    if s=='my Whats' and phrases: ins.append((s,lastw,phrases[0]))
    # no fragment echoed as a word pill
    chk('no-fragment-'+s, not (lastw and lastw.lower() in [w.lower() for w in words] and len(lastw)<4 and lastw.lower() not in ('the','and','you')), str(words))
inp='\n'.join('\t'.join(x) for x in ins)+'\n'
acc=subprocess.run([ACC,'stdin'],input=inp,capture_output=True,text=True,timeout=30).stdout.splitlines()
for (s,w,p),got in zip(ins,acc):
    base=s[:len(s)-len(w)] if w else s
    want=(p+' ') if p.lower().startswith(s.lower()) else (base+p+' ')
    ok=got.lower()==want.lower() and not got.endswith('  ') and got.endswith(' ')
    chk('insert-'+s+'->'+p, ok, '['+got+']')
print('MAC-SUMMARY fails=%d'%fails); sys.exit(1 if fails else 0)

