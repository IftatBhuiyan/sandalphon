import sys, numpy as np
from sklearn.linear_model import LogisticRegression
from sklearn.ensemble import HistGradientBoostingClassifier
from sklearn.preprocessing import StandardScaler
rows=[l.rstrip('\n').split('\t') for l in open(sys.argv[1])]
names=rows[0][4:]; d=np.array(rows[1:],dtype=float)
sid,right,mist,applied,X=d[:,0],d[:,1],d[:,2],d[:,3],d[:,4:]
learn=sid%10<6; tune=~learn
def report(name,score,mask):
    r=right[mask]; a=applied[mask]; s=score[mask]
    base_tp=((a==1)&(r==1)).sum(); base_fp=((a>=1)&(r==0)).sum()+((a==2)&(r==1)).sum()
    print(f"{name}: today accepts right {base_tp}, wrong {base_fp}; right available {int(r.sum())}")
    order=np.argsort(-s); rs=r[order]; tp=np.cumsum(rs); fp=np.cumsum(1-rs)
    for limit in (base_fp//2, base_fp, int(base_fp*1.5), base_fp*2):
        k=np.searchsorted(fp,limit,side='right')-1
        print(f"   allowing {limit} wrong: right {int(tp[k])} ({100*tp[k]/r.sum():.1f}% of available), threshold {s[order][k]:.3f}")
sc=StandardScaler().fit(X[learn])
lr=LogisticRegression(max_iter=2000,C=1.0).fit(sc.transform(X[learn]),right[learn])
report("logistic, tune",lr.predict_proba(sc.transform(X))[:,1],tune)
gb=HistGradientBoostingClassifier(max_depth=4,max_iter=200,learning_rate=0.08).fit(X[learn],right[learn])
report("boosted trees, tune",gb.predict_proba(X)[:,1],tune)
gs=HistGradientBoostingClassifier(max_depth=3,max_iter=60,learning_rate=0.1).fit(X[learn],right[learn])
report("small trees (60 x depth 3), tune",gs.predict_proba(X)[:,1],tune)
print("logistic weights:",{n:round(float(w),2) for n,w in zip(names,lr.coef_[0])})
