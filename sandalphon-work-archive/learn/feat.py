import csv, sys, numpy as np, re, os
D=os.path.expanduser('~/.cache/sandalphon-work/next/Data')
names=set()
for f in ['display.txt']:
    for l in open(f'{D}/{f}'):
        p=l.split()
        if len(p)>=2 and p[1][:1].isupper(): names.add(p[0])
for f in ['wordlist.txt','extra.txt','modern.txt']:
    for l in open(f'{D}/{f}'):
        p=l.split()
        if len(p)>=3 and p[2][:1].isupper(): names.add(p[0].lower())
def dedup(s): return re.sub(r'(.)\1+',r'\1',s)
def sound(s):
    s=s.lower().replace("'","")
    s=re.sub('ph','f',s); s=re.sub('ck','k',s); s=re.sub('[cq]','k',s); s=re.sub('z','s',s)
    s=s[:1]+re.sub('[aeiouyhw]','',s[1:])
    return dedup(s)
def extra(t,b):
    t=t.lower()
    return [1.0 if b in names else 0.0,
            1.0 if dedup(t)==dedup(b) else 0.0,
            1.0 if sound(t)==sound(b) else 0.0,
            1.0 if sorted(t)==sorted(b) else 0.0,
            float(sum(1 for a,c in zip(t,b) if a!=c)),
            1.0 if t[-1:]==b[-1:] else 0.0]
EXTRA=['bestName','doubleOnly','soundsAlike','sameLetters','posDiff','lastLetter']
def load(p):
    rows=list(csv.reader(open(p),delimiter='\t'))
    h=rows[0]; r=rows[1:]
    base=np.array([[float(x) for x in row[4:4+17]] for row in r])
    ex=np.array([extra(row[-3],row[-2]) for row in r])
    meta=np.array([[float(row[0]),float(row[1]),float(row[2]),float(row[3])] for row in r])
    return meta,base,ex,r
