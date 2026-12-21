# Fine-tunes a small ELECTRA discriminator to mark words that were typed for another word.
import sys, random, torch, time
from transformers import AutoTokenizer, ElectraForPreTraining
name=sys.argv[3] if len(sys.argv)>3 else 'google/electra-small-discriminator'
steps=int(sys.argv[2]); B=int(sys.argv[4]) if len(sys.argv)>4 else 192; dev='mps'
tok=AutoTokenizer.from_pretrained(name); model=ElectraForPreTraining.from_pretrained(name).to(dev)
random.seed(1); torch.manual_seed(1)
import os; lines=open(os.environ.get('TRAIN','train.tsv')).read().split('\n')[:-1]
def batch():
    W=[];Y=[]
    for l in random.sample(lines,B):
        w,y=l.split('\t'); w=w.split(); y=list(map(int,y.split()))
        if random.random()<0.5:
            j=random.randint(3,len(w)); w=w[:j]; y=y[:j]   # the sentence as far as it has been typed
        W.append(w);Y.append(y)
    enc=tok(W,is_split_into_words=True,padding=True,truncation=True,max_length=64,return_tensors='pt')
    lab=torch.zeros(enc['input_ids'].shape)
    for b in range(B):
        for k,wi in enumerate(enc.word_ids(b)):
            if wi is not None: lab[b,k]=Y[b][wi]
    return enc.to(dev),lab.to(dev)
opt=torch.optim.AdamW(model.parameters(),lr=1e-4,weight_decay=0.01)
sched=torch.optim.lr_scheduler.OneCycleLR(opt,max_lr=1e-4,total_steps=steps,pct_start=0.05)
lossf=torch.nn.BCEWithLogitsLoss(reduction='none',pos_weight=torch.tensor(4.0,device=dev))
model.train(); t0=time.time(); run=0
for s in range(1,steps+1):
    enc,lab=batch()
    logits=model(**enc).logits
    m=enc['attention_mask'].float()
    loss=(lossf(logits,lab)*m).sum()/m.sum()
    loss.backward(); torch.nn.utils.clip_grad_norm_(model.parameters(),1.0); opt.step(); sched.step(); opt.zero_grad()
    run=0.98*run+0.02*loss.item() if s>1 else loss.item()
    if s%200==0: print(s,"loss %.4f"%run,"%.1f it/s"%(s/(time.time()-t0)),flush=True)
model.save_pretrained(sys.argv[1]); tok.save_pretrained(sys.argv[1])
