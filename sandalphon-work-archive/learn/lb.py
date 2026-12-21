import sys, numpy as np
from sklearn.ensemble import HistGradientBoostingClassifier
rows=[l.rstrip('\n').split('\t') for l in open(sys.argv[1])]
d=np.array(rows[1:],dtype=float); names=rows[0][4:]
sid,right,mist,applied,X=d[:,0],d[:,1],d[:,2],d[:,3],d[:,4:]
learn=sid%10<6; tune=~learn
gb=HistGradientBoostingClassifier(max_depth=4,max_iter=300,learning_rate=0.06,early_stopping=False,random_state=1).fit(X[learn],right[learn])
p=gb.predict_proba(X)[:,1]
r=right[tune]; a=applied[tune]; s=p[tune]; m=mist[tune]
base=a==1
print("tune: rows",len(r),"right available",int(r.sum()),"| today right",int((base&(r==1)).sum()),"wrong",int((base&(r==0)).sum()))
for hi in (0.99,0.98,0.97,0.95,0.9):
    acc=base|(s>=hi)
    print(f"  rescue>={hi}: right {int((acc&(r==1)).sum())} wrong {int((acc&(r==0)).sum())} of which correct words damaged {int((acc&(m==0)).sum())}")
