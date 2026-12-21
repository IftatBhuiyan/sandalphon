# Trains the accept model on the learning sentences and writes it as a plain table.
import sys, numpy as np
from sklearn.ensemble import HistGradientBoostingClassifier
rows=[l.rstrip('\n').split('\t') for l in open(sys.argv[1])]
d=np.array(rows[1:],dtype=float); names=rows[0][4:]
sid,right,X=d[:,0],d[:,1],d[:,4:]
learn=sid%10<6
trees,depth=int(sys.argv[3]),int(sys.argv[4])
gb=HistGradientBoostingClassifier(max_depth=depth,max_iter=trees,learning_rate=0.08,early_stopping=False,random_state=1).fit(X[learn],right[learn])
out=[f"# Learned from real typing (136M Keystrokes, Dhakal et al., CHI 2018): how likely the best correction of a word that is not a word is the word that was meant. Summary numbers only.",
     "features "+" ".join(names), f"base {float(gb._baseline_prediction.ravel()[0]):.6f}"]
for it in gb._predictors:
    nodes=it[0].nodes
    out.append(" ".join(f"L{n['value']:.5f}" if n['is_leaf'] else f"{n['feature_idx']}:{n['num_threshold']:.6g}:{n['left']}:{n['right']}" for n in nodes))
open(sys.argv[2],'w').write("\n".join(out)+"\n")
p=gb.predict_proba(X[:5])[:,1]; print("check",[round(float(x),5) for x in p]); print(rows[1][4:])
