"""Freeze an external corpus by commit and digest; never include personal data."""
import base64
import gzip
import hashlib
import json
import random
import subprocess
import sys
import time
from pathlib import Path

REV="0b36d3fcdf524fc3388e7713839ec4530ad1304e"
SHA="00687bff34192338ea27a9fadb4f621ddab17ab1665b50da56bcaf0e68eeadda"
def freeze(dest):
    path=f"repos/metasequoiaime/chinese-ime-lm/contents/eval/sentences-ctx-v1/sampled.jsonl.gz?ref={REV}"
    data=base64.b64decode(json.loads(subprocess.check_output(["gh","api",path]))["content"])
    assert hashlib.sha256(data).hexdigest()==SHA
    rows=[json.loads(line) for line in gzip.decompress(data).splitlines()]
    rng=random.Random(1500)
    rng.shuffle(rows)
    out=[]
    used=set()
    for row in rows:
        if row['style']!='full' or len(row['input'])<5 or row['gold'] in used:continue
        if not row['input'].isascii() or not row['input'].isalpha():continue
        used.add(row['gold'])
        code=row['input']
        kind='clean'
        if len(out)%2:
            i=rng.randrange(len(code)-1)
            kind=rng.choice(['drop','double','swap','neighbor'])
            k=code[i]
            if kind=='swap' and code[i]==code[i+1]:kind='drop'
            keyboard=next(s for s in ['qwertyuiop','asdfghjkl','zxcvbnm'] if k in s)
            near=keyboard[keyboard.index(k)-1 if k!=keyboard[0] else 1]
            edited={'drop':'','double':k+k,'swap':code[i+1]+k,'neighbor':near}[kind]
            code=code[:i]+edited+code[i+1+(kind=='swap'):]
        out.append([row['id'],kind,code,row['gold'],row['context'][-32:],row['level']])
        if len(out)==3000:break
    assert len(out)==3000
    dest.write_text(json.dumps(out,ensure_ascii=False),'utf8')
    print("Frozen",len(out),hashlib.sha256(dest.read_bytes()).hexdigest())

def compare(old,new):
    a,b=(json.loads(p.read_text('utf8')) for p in (old,new))
    assert len(a)==len(b)==3000 and all(x[:4]==y[:4] for x,y in zip(a,b))
    for clean in (True,False):
        rows=[(x,y) for x,y in zip(a,b) if (x[1]=='clean')==clean]
        for k in [1,3]:
            def ok(r):return r[3] in r[4][:k]
            before=sum(ok(x) for x,y in rows)
            after=sum(ok(y) for x,y in rows)
            lost=sum(ok(x) and not ok(y) for x,y in rows)
            print('clean' if clean else 'typo','top',k,before,after,'gained',after-before+lost,'lost',lost,
                  'delta_pp',round(100*(after-before)/len(rows),3))
    for group in ('word','clause'):
        rows=[(x,y) for x,y in zip(a,b) if x[2]==group and x[1]!='clean']
        print(group,'typo',len(rows),'top3',sum(x[3] in x[4][:3] for x,y in rows),
              sum(y[3] in y[4][:3] for x,y in rows))
    source=old.with_name("holdout.json")
    if source.exists():
        data=json.loads(source.read_text("utf8"))
        assert [x[0] for x in data]==[x[0] for x in a]
        long=[(x,y) for x,y,z in zip(a,b,data) if x[1]!='clean' and len(z[2])>18]
        for k in (1,3):
            print("long typo",len(long),"top",k,sum(x[3] in x[4][:k] for x,y in long),
                  sum(y[3] in y[4][:k] for x,y in long))

def run(data,dest):
    import engine
    timings=[]
    result=[]
    for uid,kind,code,gold,prior,level in json.loads(data.read_text('utf8')):
        engine.api.RimeClearComposition(engine.session)
        engine.commit()
        engine.api.RimeSetProperty(engine.session,b'miro_previous',prior.encode())
        for ch in code:
            start=time.perf_counter()
            _,items=engine.keypress(ch)
            timings.append((time.perf_counter()-start)*1000)
        result.append([uid,kind,level,gold,items[:7]])
    timings.sort()
    percentiles={f'p{int(p*100)}':round(timings[int(len(timings)*p)],3) for p in [.5,.95,.99]}
    print('key latency ms',percentiles)
    dest.with_suffix('.timing.json').write_text(json.dumps(percentiles),'utf8')
    for group in ["clean","typo"]:
        part=[r for r in result if (r[1]=='clean')==(group=='clean')]
        print(group,len(part),sum(r[4][:1]==[r[3]] for r in part),sum(r[3] in r[4][:3] for r in part))
    dest.write_text(json.dumps(result,ensure_ascii=False),'utf8')
    engine.api.RimeDestroySession(engine.session)
    engine.api.RimeFinalize()

if __name__=="__main__":
    if sys.argv[1]=="freeze":freeze(Path(sys.argv[2]))
    elif sys.argv[1]=="compare":compare(Path(sys.argv[2]),Path(sys.argv[3]))
    else:run(Path(sys.argv[1]),Path(sys.argv[2]))
