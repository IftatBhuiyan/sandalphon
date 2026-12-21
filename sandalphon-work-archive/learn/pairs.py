import sys, numpy as np, collections
from sklearn.ensemble import HistGradientBoostingClassifier
def load(f):
    rows=[l.rstrip('\n').split('\t') for l in open(f)]
    names=rows[0][4:-4]; d=np.array([r[:-4] for r in rows[1:]],dtype=float); w=[(r[-2],r[-1]) for r in rows[1:]]
    return names,d,w
names,B,Bw=load('lbw-big.tsv'); _,T,Tw=load('lbw-tune.tsv')
sid=B[:,0]; A=(sid%10<3); M=~A   # table from A, model from M
pos=collections.Counter(); tot=collections.Counter()
for i in np.where(A)[0]:
    tot[Bw[i]]+=1; pos[Bw[i]]+=B[i,1]
base=B[A,1].mean()
def feat(ws,k=20.0):
    r=np.array([ (pos[w]+k*base)/(tot[w]+k) for w in ws]); n=np.array([min(tot[w],1000) for w in ws])
    return np.column_stack([np.log(r/(1-r)), np.log1p(n)])
def fit(X,y): return HistGradientBoostingClassifier(max_depth=4,max_iter=200,learning_rate=0.08,early_stopping=False,random_state=1).fit(X,y)
XM=B[M,4:]; yM=B[M,1]; XT=T[:,4:]; yT=T[:,1]; mT=T[:,2]; aT=T[:,3]
FM=feat([Bw[i] for i in np.where(M)[0]]); FT=feat(Tw)
print("pairs in table",len(tot),"tune rows with a seen pair (n>=5):",np.mean([tot[w]>=5 for w in Tw]).round(3), "of tune positives:",np.mean([tot[w]>=5 for w,y in zip(Tw,yT) if y==1]).round(3))
key=[(int(T[i,0]),int(float(open and 0) or 0),Tw[i],int(yT[i])) for i in range(len(Tw))]
rows=[l.rstrip('\n').split('\t') for l in open('lbw-tune.tsv')][1:]
key=[(r[0],r[-3],r[-2],r[-1],r[1]) for r in rows]
for name,XA,XB in (("evidence only",XM,XT),("evidence + pair table",np.column_stack([XM,FM]),np.column_stack([XT,FT]))):
    p=fit(XA,yM).predict_proba(XB)[:,1]
    best={}
    for k,pp,y,m in zip(key,p,yT,mT):
        if k not in best or pp>best[k][0]: best[k]=(pp,y,m)
    v=np.array(list(best.values())); o=np.argsort(-v[:,0]); y=v[o,1]; tp=np.cumsum(y); fp=np.cumsum(1-y)
    print(name,"| distinct cases",len(v),"positives",int(y.sum()),"|"," ; ".join(f"wrong<={lim}: right {int(tp[np.searchsorted(fp,lim,side='right')-1])}" for lim in (5,10,20,40,80,160)))
    for thr in (0.95,0.9,0.8):
        a=p>=thr; print(f"   raw thr {thr}: right {int((a&(yT==1)).sum())} wrong {int((a&(yT==0)).sum())}")
