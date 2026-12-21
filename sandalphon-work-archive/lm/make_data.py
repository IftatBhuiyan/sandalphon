# Plants realistic real-word slips into clean public sentences. Output: one line per sentence, "words<TAB>labels".
import sys, json, random
from common import *
random.seed(5)
V=vocab(); tab=json.load(open('noise.json'))
EDGE=".,!?;:\"()[]"
def sentences():
    for l in open('text/eng_sentences.tsv'):
        p=l.rstrip('\n').split('\t')
        if len(p)==3: yield p[2]
    for l in open('text/'+(sys.argv[3] if len(sys.argv)>3 else 'news.txt')): yield l.rstrip('\n')
ncache={}
def near(w):
    if w not in ncache: ncache[w]=neighbours(w,V) if 2<=len(w)<=14 else {}
    return ncache[w]
def pick(d):
    r=random.random()*sum(d.values())
    for k,v in d.items():
        r-=v
        if r<=0: return k
    return k
n=0; limit=int(sys.argv[2]); out=open(sys.argv[1],'w'); planted=0
src=list(sentences()); random.shuffle(src)
for s in src:
    words=[w.strip(EDGE).replace("’","'") for w in s.split()]
    words=[w for w in words if w]
    if not 4<=len(words)<=28 or not all(WORD.match(w) for w in words): continue
    if sum(w.lower() in V for w in words)<len(words)-1: continue
    if random.random()<0.2: words=[w.lower() for w in words]
    labels=[0]*len(words)
    if random.random()<0.6:
        low=[w.lower() for w in words]
        wt=[]
        for w in low:
            t=tab.get(w)
            a=(sum(t["typed"].values())/t["n"]) if t and t["n"]>=20 else 0.0
            g=0.004 if near(w) else 0.0
            wt.append(0.5*min(a,0.2)+0.5*g+ (0.0005 if (a or g) else 0))
        if sum(wt)>0:
            for _ in range(1 if random.random()<0.85 else 2):
                i=random.choices(range(len(words)),weights=wt)[0]
                if labels[i]: continue
                w=low[i]; t=tab.get(w)
                if t and t["n"]>=20 and (random.random()<0.7 or not near(w)): new=pick(t["typed"])
                elif near(w): new=pick(near(w))
                else: continue
                words[i]=recase(words[i],new); labels[i]=1; planted+=1
    out.write(" ".join(words)+"\t"+" ".join(map(str,labels))+"\n"); n+=1
    if n>=limit: break
print(n,"sentences,",planted,"slips planted")
