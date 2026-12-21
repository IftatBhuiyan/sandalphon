# The fine-tuned discriminator as a Core ML model: token ids in, one logit per token out.
import sys, torch, numpy as np, coremltools as ct
from transformers import ElectraForPreTraining, AutoTokenizer
mdir,out=sys.argv[1],sys.argv[2]
class Wrap(torch.nn.Module):
    def __init__(s,m): super().__init__(); s.m=m
    def forward(s,ids,mask): return s.m(input_ids=ids,attention_mask=mask)[0]
m=ElectraForPreTraining.from_pretrained(mdir,torchscript=True).eval(); w=Wrap(m)
N=64
ids=torch.zeros((1,N),dtype=torch.int32); mask=torch.ones((1,N),dtype=torch.int32)
tr=torch.jit.trace(w,(ids,mask))
ml=ct.convert(tr,inputs=[ct.TensorType(name="ids",shape=(1,N),dtype=np.int32),ct.TensorType(name="mask",shape=(1,N),dtype=np.int32)],
              outputs=[ct.TensorType(name="logits")],minimum_deployment_target=ct.target.macOS14,compute_precision=ct.precision.FLOAT32)
ml.save(out)
tok=AutoTokenizer.from_pretrained(mdir)
e=tok("Can you resent me the email".split(),is_split_into_words=True,padding='max_length',max_length=N,return_tensors='pt')
a=w(e['input_ids'].int(),e['attention_mask'].int()).detach().numpy()[0,:8]
b=ml.predict({"ids":e['input_ids'].numpy().astype(np.int32),"mask":e['attention_mask'].numpy().astype(np.int32)})["logits"][0,:8]
print("torch ",np.round(a,2)); print("coreml",np.round(b,2))
