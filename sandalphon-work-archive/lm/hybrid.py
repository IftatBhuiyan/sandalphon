# Does the sentence model add to what the engine already knows at look-back? Learns the decision with and without
# its numbers on the learning sentences and compares on the sentences held apart.
import sys, numpy as np
from sklearn.ensemble import HistGradientBoostingClassifier
L=sys.argv[1]; lmL,lmT=sys.argv[2],sys.argv[3]
def load(f,cut):
    rows=[l.rstrip('\n').split('\t') for l in open(f)]
    return rows[0], rows[1:]
_,B=load(L+'/lb-cross.tsv',0); _,T=load(L+'/lbw-tune.tsv',4)
XB=np.array([r[4:] for r in B],dtype=float); yB=np.array([int(r[1]) for r in B]); sB=np.array([int(r[0]) for r in B])
XT=np.array([r[4:-4] for r in T],dtype=float); yT=np.array([int(r[1]) for r in T]); mT=np.array([int(r[2]) for r in T])
FB=np.loadtxt(lmL); FT=np.loadtxt(lmT)
def lm(F,cols):
    a=F[:,cols]; return np.column_stack([a, a[:,0]-a[:,1]])
key=[(r[0],r[-3],r[-2],r[-1]) for r in T]
typed=[r[-2] for r in T]; best=[r[-1] for r in T]
infl=np.array([a.startswith(b) or b.startswith(a) for a,b in zip(typed,best)])
def weights(X,s):
    _,case,n=np.unique(np.column_stack([s,X]),axis=0,return_inverse=True,return_counts=True)
    return 1.0/n[case.ravel()]
def run(name,XA,XE):
    g=HistGradientBoostingClassifier(max_depth=4,max_iter=300,learning_rate=0.08,early_stopping=False,random_state=1).fit(XA,yB,sample_weight=weights(XA,sB))
    p=g.predict_proba(XE)[:,1]
    best={}
    for k,pp,y in zip(key,p,yT):
        if k not in best or pp>best[k][0]: best[k]=(pp,y)
    v=np.array(list(best.values())); o=np.argsort(-v[:,0]); y=v[o,1]; tp=np.cumsum(y); fp=np.cumsum(1-y)
    print(f"{name}: distinct cases {len(v)}, right ones {int(y.sum())} | "+" ; ".join(f"wrong<={lim}: right {int(tp[np.searchsorted(fp,lim,side='right')-1])}" for lim in (5,10,20,40,80)))
    o=np.argsort(-p); tp=np.cumsum(yT[o]); fp=np.cumsum(1-yT[o]); dm=np.cumsum(mT[o]==0)
    print("     every line: "+" ; ".join(f"wrong<={lim}: right {int(tp[np.searchsorted(fp,lim,side='right')-1])} (correct words changed {int(dm[np.searchsorted(fp,lim,side='right')-1])})" for lim in (50,100,200,400)), "| right ones in all",int(yT.sum()),"of which word and its own ending",int((yT[infl]).sum()))
    return p
run("engine only",XB,XT)
run("engine + sentence model, two words after",np.column_stack([XB,lm(FB,[0,1])]),np.column_stack([XT,lm(FT,[0,1])]))
run("engine + sentence model, whole sentence",np.column_stack([XB,lm(FB,[0,1]),lm(FB,[2,3])]),np.column_stack([XT,lm(FT,[0,1]),lm(FT,[2,3])]))
