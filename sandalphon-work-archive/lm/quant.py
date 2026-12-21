import sys, numpy as np, coremltools as ct, coremltools.optimize.coreml as cto
src,dst=sys.argv[1],sys.argv[2]
m=ct.models.MLModel(src)
q=cto.linear_quantize_weights(m,cto.OptimizationConfig(global_config=cto.OpLinearQuantizerConfig(mode="linear_symmetric",weight_threshold=512)))
q.save(dst)
rng=np.random.default_rng(0); d=[]
for _ in range(20):
    n=int(rng.integers(6,30)); ids=np.zeros((1,64),np.int32); mask=np.zeros((1,64),np.int32)
    ids[0,:n]=rng.integers(1000,20000,n); ids[0,0]=101; ids[0,n-1]=102; mask[0,:n]=1
    a=m.predict({"ids":ids,"mask":mask})["logits"][0,:n]; b=q.predict({"ids":ids,"mask":mask})["logits"][0,:n]
    d.append(np.abs(a-b).max())
print("max logit difference over 20 random inputs: %.3f, mean of maxima %.3f"%(max(d),np.mean(d)))
