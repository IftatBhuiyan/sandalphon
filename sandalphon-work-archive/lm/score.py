# The sentence model's opinion of each look-back case: the logit that the word as typed is wrong, and the same for
# the candidate put in its place, with two words after it (as at look-back) and with the whole sentence.
import sys, torch
from transformers import AutoTokenizer, ElectraForPreTraining
from common import recase
mdir,evid,sent,out=sys.argv[1:5]; dev=sys.argv[5] if len(sys.argv)>5 else 'mps'
tok=AutoTokenizer.from_pretrained(mdir); model=ElectraForPreTraining.from_pretrained(mdir).to(dev).eval()
lines=[l.rstrip('\n').split('\t') for l in open(sent)]
rows=[l.rstrip('\n').split('\t') for l in open(evid)][1:]
need={}; keys=[]
for r in rows:
    T=lines[int(r[-4])][1].split(); k=int(r[-3]); c=recase(T[k],r[-1])
    ks=[]
    for words in (T[:k+3],T):
        for w in (T[k],c):
            key=(" ".join(words[:k]+[w]+words[k+1:]),k); need.setdefault(key,None); ks.append(key)
    keys.append(ks)
todo=sorted(need,key=lambda x:len(x[0])); B=512
with torch.no_grad():
    for i in range(0,len(todo),B):
        chunk=todo[i:i+B]
        enc=tok([c[0].split() for c in chunk],is_split_into_words=True,padding=True,truncation=True,max_length=64,return_tensors='pt')
        lg=model(**enc.to(dev)).logits.cpu()
        for b,(s,k) in enumerate(chunk):
            v=[lg[b,j].item() for j,wi in enumerate(enc.word_ids(b)) if wi==k]
            need[(s,k)]=max(v) if v else 0.0
        if (i//B)%50==0: print(i,len(todo),flush=True)
with open(out,'w') as f:
    for ks in keys: f.write("\t".join("%.4f"%need[k] for k in ks)+"\n")
print("rows",len(rows),"distinct strings",len(todo))
