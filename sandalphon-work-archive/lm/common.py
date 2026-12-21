import re, random, collections, math, os
HOME=os.path.expanduser('~')
DATA=HOME+'/.cache/sandalphon-work/next/Data'
WORD=re.compile(r"^[A-Za-z]+(?:'[A-Za-z]+)*$")
def sid(meant):
    h=5381
    for b in meant.lower().encode(): h=((h*33)&0xFFFFFFFFFFFFFFFF)^b
    return h%1000
def vocab():
    f={}
    for l in open(DATA+'/unigrams.txt',encoding='utf-8-sig'):
        p=l.split()
        if len(p)==2 and p[1].isdigit(): f[p[0].lower()]=max(f.get(p[0].lower(),0),int(p[1]))
    for l in open(DATA+'/wordlist.txt'):
        if l.startswith('#'): continue
        p=l.split()
        if len(p)>=2 and p[1].isdigit(): f[p[0].lower()]=max(f.get(p[0].lower(),0),int(p[1]))
        elif p: f.setdefault(p[0].lower(),1000)
    return f
ROWS=["qwertyuiop","asdfghjkl","zxcvbnm"]
ADJ=collections.defaultdict(set)
for r,row in enumerate(ROWS):
    for c,ch in enumerate(row):
        for rr in (r-1,r,r+1):
            if 0<=rr<3:
                for cc in (c-1,c,c+1):
                    if 0<=cc<len(ROWS[rr]) and ROWS[rr][cc]!=ch: ADJ[ch].add(ROWS[rr][cc])
def neighbours(w,V):
    """Real words one slip away from w: {word: weight}."""
    out=collections.defaultdict(float)
    L='abcdefghijklmnopqrstuvwxyz'
    for i in range(len(w)):
        t=w[:i]+w[i+1:]
        if t in V and t!=w: out[t]+=0.35*(2.0 if i==len(w)-1 else 1.0)
        if i+1<len(w) and w[i]!=w[i+1]:
            t=w[:i]+w[i+1]+w[i]+w[i+2:]
            if t in V: out[t]+=0.2
        for c in L:
            if c==w[i]: continue
            t=w[:i]+c+w[i+1:]
            if t in V: out[t]+=0.25 if c in ADJ[w[i]] else 0.06
    for i in range(len(w)+1):
        for c in L:
            t=w[:i]+c+w[i:]
            if t in V: out[t]+=0.12 if (i>0 and (c==w[i-1] or c in ADJ[w[i-1]])) or i==len(w) else 0.04
    return {t:wt*(math.log10(V[t]+10)**2) for t,wt in out.items()}
def recase(orig,new):
    if orig.isupper() and len(orig)>1: return new.upper()
    if orig[:1].isupper(): return new[:1].upper()+new[1:]
    return new
