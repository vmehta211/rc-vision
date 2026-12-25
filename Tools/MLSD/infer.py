#!/usr/bin/env python3
"""Offline official M-LSD TFLite inference; never reads benchmark reference labels.
Dependencies are confined to a development venv, not the iOS application.
"""
import argparse, hashlib, json, time
from pathlib import Path
import cv2
import numpy as np
import tensorflow as tf
p=argparse.ArgumentParser();p.add_argument('manifest',type=Path);p.add_argument('model',type=Path);p.add_argument('output',type=Path);a=p.parse_args()
it=tf.lite.Interpreter(model_path=str(a.model),num_threads=2);it.allocate_tensors();inp=it.get_input_details()[0];outs=it.get_output_details();size=int(inp['shape'][1]);rows=[]
for case in json.loads(a.manifest.read_text())['cases']:
 path=a.manifest.parent/case['frame'];data=path.read_bytes();header,pixels=data.split(b'\n',1);_,w,h,pts=header.decode().split();w,h=int(w),int(h)
 bgra=np.frombuffer(pixels,np.uint8).reshape(h,w,4)
 # Official Gradio demo accepts RGB arrays. Alpha is ignored by zero stem weights.
 rgb=bgra[:,:,[2,1,0]];image=cv2.resize(rgb,(size,size),interpolation=cv2.INTER_AREA)
 x=np.concatenate([image,np.ones((size,size,1),np.uint8)],axis=-1).astype(np.float32)[None]
 start=time.perf_counter();it.set_tensor(inp['index'],x);it.invoke();ms=(time.perf_counter()-start)*1000
 points=it.get_tensor(outs[0]['index'])[0];scores=it.get_tensor(outs[1]['index'])[0];vmap=it.get_tensor(outs[2]['index'])[0];lines=[]
 for (y,x),score in zip(points,scores):
  dx1,dy1,dx2,dy2=map(float,vmap[y,x]);length=np.hypot(dx1-dx2,dy1-dy2)
  if score<.05 or length<5:continue
  lines.append({'a':{'x':2*(x+dx1)/size,'y':2*(y+dy1)/size},'b':{'x':2*(x+dx2)/size,'y':2*(y+dy2)/size},'score':float(score)})
 rows.append({'id':case['id'],'frameSHA256':hashlib.sha256(pixels).hexdigest(),'width':w,'height':h,'inferenceMS':ms,'segments':lines})
a.output.parent.mkdir(parents=True,exist_ok=True)
a.output.write_text(json.dumps({'modelSHA256':hashlib.sha256(a.model.read_bytes()).hexdigest(),'model':a.model.name,'manifestSHA256':hashlib.sha256(a.manifest.read_bytes()).hexdigest(),'cases':rows},indent=2))
print(a.model.name,len(rows),'frames',sum(len(r['segments']) for r in rows),'segments')
