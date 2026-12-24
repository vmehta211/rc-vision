#!/usr/bin/env python3
"""Compare Core ML tensors with the pinned ONNX reference on generated, nonprivate inputs."""
import argparse,json
from pathlib import Path
import coremltools as ct,cv2,numpy as np
p=argparse.ArgumentParser(description=__doc__);p.add_argument('onnx',type=Path);p.add_argument('coreml',type=Path);p.add_argument('report',type=Path);a=p.parse_args()
models={n:ct.models.MLModel(str(a.coreml/(n+'.mlpackage')),compute_units=ct.ComputeUnit.CPU_ONLY) for n in ['NanoTemplate','NanoSearch','NanoHead']}
bb=cv2.dnn.readNetFromONNX(str(a.onnx/'nanotrack_backbone_sim.onnx'));head=cv2.dnn.readNetFromONNX(str(a.onnx/'nanotrack_head_sim.onnx'));rows=[]
for case in ['gray','pattern','noise']:
    rng=np.random.default_rng(24)
    def image(edge):
        if case=='gray':return np.full((1,3,edge,edge),160,dtype=np.float32)
        if case=='noise':return rng.integers(0,256,(1,3,edge,edge)).astype(np.float32)
        y,x=np.mgrid[:edge,:edge];return np.stack([(x*3+y*5)%256,(x*7+y*2)%256,(x*2+y*11)%256])[None].astype(np.float32)
    def compare(name,ref,got):
        error=np.abs(ref-got);ok=bool(np.all(error <= 0.001+0.0001*np.abs(ref)))
        rows.append({'case':case,'model':name,'shape':list(ref.shape),'maxAbs':float(error.max()),'meanAbs':float(error.mean()),'passed':ok})
        if not ok:raise ValueError(rows[-1])
    features=[]
    for name,edge in [('NanoTemplate',127),('NanoSearch',255)]:
        value=image(edge);bb.setInput(value);ref=bb.forward();got=models[name].predict({'image':value})['features'];compare(name,ref,got);features.append((ref,got))
    head.setInput(features[0][0],'input1');head.setInput(features[1][0],'input2');reference=head.forward(['output1','output2'])
    direct=models['NanoHead'].predict({'template':features[0][0],'search':features[1][0]})
    chained=models['NanoHead'].predict({'template':features[0][1],'search':features[1][1]})
    for name,ref in zip(['scores','boxes'],reference):compare('head-'+name,ref,direct[name]);compare('chained-'+name,ref,chained[name])
a.report.parent.mkdir(parents=True,exist_ok=True);a.report.write_text(json.dumps({'coremltools':ct.__version__,'opencv':cv2.__version__,'comparisons':rows},indent=2));print(f'{len(rows)} tensor comparisons passed')
