# P(typed | meant) for real-word slips, from the learning side of the development typing data. Output stays outside the repository.
import sys, json, collections
from common import *
V=vocab(); pair=collections.Counter(); seen=collections.Counter()
for line in open(HOME+'/.cache/sandalphon-work/aalto/all/final-dev.tsv'):
    p=line.rstrip('\n').split('\t')
    if len(p)!=2 or sid(p[0])%10>=6: continue
    M=p[0].lower().split(); T=p[1].lower().split()
    if len(M)!=len(T): continue
    for m,t in zip(M,T):
        seen[m]+=1
        if m!=t and t in V and WORD.match(t): pair[(m,t)]+=1
tab=collections.defaultdict(dict)
for (m,t),n in pair.items():
    if n>=3: tab[m][t]=n
out={m:{"n":seen[m],"typed":d} for m,d in tab.items()}
json.dump(out,open('noise.json','w'))
tot=sum(seen.values()); err=sum(sum(d.values()) for d in tab.values())
print(len(out),"words with slips;",err,"slips in",tot,"words: rate %.4f"%(err/tot))
