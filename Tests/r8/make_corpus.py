import sqlite3, random, re, shutil, os
B=os.path.expanduser('~/emu_test/bench')
src=B+'/real_clean.sqlite'
con=sqlite3.connect(src)
rows=[r[0] for r in con.execute("select sentence from style_sentences order by id")]
seeds=set(open(B+'/seeds.txt').read().splitlines()) if os.path.exists(B+'/seeds.txt') else set()
cand=[s for s in rows if s not in seeds and len(s.split())>=4 and len(s)<=120 and not re.search(r'https?://|[{}<>\[\]=_/\\\\]|\d{3,}', s)]
random.seed(42); random.shuffle(cand)
test=cand[:60]
con.close()
shutil.copy(src, B+'/train.sqlite')
t=sqlite3.connect(B+'/train.sqlite')
t.executemany("delete from style_sentences where sentence=?", [(s,) for s in test]); t.commit(); t.close()
eng=[l for l in open(B+'/english.txt').read().splitlines() if l.strip()]
with open(B+'/corpus.tsv','w') as f:
    for s in test: f.write('chetan\t'+' '.join(s.split())+'\n')
    for s in eng: f.write('english\t'+s+'\n')
print('candidates',len(cand),'test',len(test),'english',len(eng))
