import os,re,sys
t=open(os.path.expandvars('$HOME/emu_test/r7c/android_r8.txt')).read()
fails=0
def check(n,ok,d):
    global fails
    if not ok: fails+=1
    print(("PASS " if ok else "FAIL ")+n+" :: "+d)
def case(name):
    m=re.search(r'CASE\['+re.escape(name)+r'\] \{words=\[(.*?)\] phrases=\[(.*?)\]\}', t)
    if not m: return None
    return [w.strip() for w in m.group(1).split(',') if w.strip()], m.group(2)
m=re.search(r'APPVERSION text="TemkarKeys v(1\.\d+)"',t); check('container-app-version',bool(m),m.group(1) if m else 'missing')
for n in ['to%sdo%sit%squi','qui','quicly','th','wh','xyzq']:
    c=case(n)
    if not c: check('pills-'+n,False,'no log'); continue
    w=[x.lower() for x in c[0]]
    typed=n.split('%s')[-1]
    check('pills-'+n, len(w)==len(set(w)) and typed not in w[:0] and 'quicly' not in w and (typed not in w or typed in ('the',)) and len(w)>=3, str(c[0])+' | '+c[1])
for n in ['becasue','adn','thier','acheive','quicly']:
    m=re.search(r'AUTOCORRECT\['+n+r'\] -> "(.*?)"',t)
    want={'becasue':'because','adn':'and','thier':'their','acheive':'achieve','quicly':'quickly'}[n]
    check('autocorrect-'+n, bool(m) and m.group(1).lower()==want+' ', m.group(1) if m else 'missing')
m=re.search(r'ACCEPT field=\[?"(.*?)"',t)
check('accept-one-trailing-space', bool(m) and m.group(1).startswith('to do it ') and m.group(1).endswith(' ') and not m.group(1).endswith('  '), m.group(1) if m else 'missing')
m=re.search(r'RECALL inserted field="(.*?)"',t)
check('recall-inserted', bool(m) and m.group(1).lower().startswith('my whatsapp number is +84 900 000 000') and not m.group(1).endswith('  '), m.group(1) if m else 'missing')
for n in ['quic','tha','beca','Map','my%sWhats']:
    m=re.search(r'R9CASE\['+re.escape(n)+r'\] \{words=\[(.*?)\] phrases=\[(.*?)\]\}', t)
    a=re.search(r'R9ACCEPT\['+re.escape(n)+r'\] phrase=\[(.*?)\] field=\["(.*?)"', t)
    if not m or not a: check('r9-'+n, False, 'missing'); continue
    ws=[w.strip() for w in m.group(1).split(',') if w.strip()]
    allp=[x.lower() for x in ws]
    check('r9-pills-'+n, len(allp)==len(set(allp)) and len(ws)>=2, str(ws)+' | '+m.group(2))
    ph=a.group(1); fld=a.group(2); typed=n.replace('%s',' '); frag=typed.split(' ')[-1]
    base=typed[:len(typed)-len(frag)]
    want=(ph if ph.lower().startswith(typed.lower()) else base+ph)+' '
    check('r9-insert-'+n, bool(ph) and ph not in ('NOLOG','NOPHRASE') and not ph.startswith('NOTFOUND') and fld.lower()==want.lower() and not fld.endswith('  '), 'phrase=['+ph+'] field=['+fld+']')

def r10(n):
    m=re.search(r'R10CASE\['+re.escape(n)+r'\] \{words=\[(.*?)\] phrases=\[(.*?)\]\}', t)
    if not m: return None
    return [w.strip() for w in m.group(1).split(',') if w.strip()], [p.strip() for p in m.group(2).split(',') if p.strip()]
m=re.search(r'R10TYPED field="(.*?)"',t)
check('r10-typed-corrected', bool(m) and m.group(1)=='zorbex cat ', m.group(1) if m else 'missing')
c=r10('zor')
check('r10-unlearned-zorbix', bool(c) and not any('zorbix' in x.lower() for x in c[0]+c[1]) and any(x.lower()=='zorbex' for x in c[0]), str(c))
c=r10('zorbex')
check('r10-relearned-zorbex-cat', bool(c) and any(x.lower()=='cat' for x in c[0]), str(c))
for n in ['ctx','ctx2']:
    c=r10(n)
    bad=[p for p in (c[1] if c else []) if p.lower() in ('that you','i live in a lot','and the','and i')]
    check('r10-context-'+n, bool(c) and len(c[0])>=3 and len(c[0])+len(c[1])>=4 and not bad, str(c))

m=re.search(r'R11TYPED1 field="(.*?)"',t); check('r11-first-letter-capital', bool(m) and m.group(1)=='Hello', m.group(1) if m else 'missing')
m=re.search(r'R11TYPED2 field="(.*?)"',t); check('r11-auto-capital-after-period', bool(m) and m.group(1)=='Hello. How are you', m.group(1) if m else 'missing')
m=re.search(r'R11TYPED3 field="(.*?)"',t); check('r11-shift-off-after-one-letter', bool(m) and m.group(1)=='Hi there', m.group(1) if m else 'missing')
m=re.search(r'R11TYPED4 field="(.*?)"',t); check('r11-after-question-exclaim', bool(m) and m.group(1)=='Really? Yes! Ok', m.group(1) if m else 'missing')
m=re.search(r'R11PILLS_START \{words=\[(.*?)\]',t); ws=[w.strip() for w in m.group(1).split(',') if w.strip()] if m else []
check('r11-pills-capitalized-at-start', bool(ws) and all(w[0].isupper() for w in ws), str(ws))
m=re.search(r'R11PILLS_MID \{words=\[(.*?)\]',t); ws=[w.strip() for w in m.group(1).split(',') if w.strip()] if m else []
check('r11-pills-lowercase-mid-sentence', bool(ws) and all(w[0].islower() for w in ws), str(ws))
print('ANDROID-SUMMARY fails=%d'%fails)
