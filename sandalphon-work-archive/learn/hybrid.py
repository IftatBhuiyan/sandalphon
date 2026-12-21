import sys, numpy as np
from sklearn.ensemble import HistGradientBoostingClassifier
from sklearn.linear_model import LogisticRegression
from sklearn.preprocessing import StandardScaler
rows=[l.rstrip('\n').split('\t') for l in open(sys.argv[1])]
d=np.array(rows[1:],dtype=float)
sid,right,mist,applied,X=d[:,0],d[:,1],d[:,2],d[:,3],d[:,4:]
learn=sid%10<6; tune=~learn
for name,model,Xt in (("trees",HistGradientBoostingClassifier(max_depth=4,max_iter=200,learning_rate=0.08),X),):
    p=model.fit(Xt[learn],right[learn]).predict_proba(Xt)[:,1]
    r=right[tune]; a=applied[tune]; s=p[tune]; m=mist[tune]
    base=(a==1)
    print("today: right",int((base&(r==1)).sum()),"wrong",int((base&(r==0)).sum()), "of which damage to correct words",int((base&(m==0)).sum()))
    for hi in (0.99,0.98,0.97,0.95,0.93):
        for lo in (0.0,0.3,0.5,0.6):
            acc=(base&(s>=lo))|(s>=hi)
            print(f"  rescue>={hi} veto<{lo}: right {int((acc&(r==1)).sum())} wrong {int((acc&(r==0)).sum())} damage {int((acc&(m==0)).sum())}")
