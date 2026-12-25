#!/usr/bin/env python3
"""Image-only student inference. No reference files, labels or saved course input."""
import argparse,hashlib,json,time
from pathlib import Path
import cv2,numpy as np,torch
from model import CourseNet
from geometry import polygon_from_mask,polygon_mask
p=argparse.ArgumentParser();p.add_argument('manifest',type=Path);p.add_argument('checkpoint',type=Path);p.add_argument('output',type=Path);a=p.parse_args();a.output.mkdir(parents=True,exist_ok=True)
torch.set_num_threads(4);checkpoint=torch.load(a.checkpoint,map_location='cpu',weights_only=False);net=CourseNet(pretrained=False);net.load_state_dict(checkpoint['state']);net.eval();size=checkpoint['size'];rows=[];predictions={}
with torch.inference_mode():
 for case in json.loads(a.manifest.read_text())['cases']:
  blob=(a.manifest.parent/case['frame']).read_bytes();header,pixels=blob.split(b'\n',1);_,w,h,_=header.decode().split();w,h=int(w),int(h)
  if not 16<=w<=640 or not 16<=h<=640 or len(pixels)!=w*h*4:raise ValueError('Invalid frame')
  image=np.frombuffer(pixels,np.uint8).reshape(h,w,4)[:,:,[2,1,0]];resized=cv2.resize(image,(size,size),interpolation=cv2.INTER_AREA);start=time.perf_counter()
  logits,presence=net(torch.from_numpy(resized.transpose(2,0,1)[None].copy()).float()/255);scores=logits.softmax(1)[0].numpy();classes=cv2.resize(scores.argmax(0).astype(np.uint8),(w,h),interpolation=cv2.INTER_NEAREST);probability=float(presence.sigmoid().item())
  outer=polygon_from_mask(classes>0);inner=polygon_from_mask(classes==2);reason=None
  _,_,stats,_=cv2.connectedComponentsWithStats((classes==2).astype(np.uint8),8)
  islands=sorted([int(v) for v in stats[1:,cv2.CC_STAT_AREA] if v>=.003*w*h],reverse=True)
  ambiguous=len(islands)>1 and islands[1]>=islands[0]*.15
  if probability<.5:reason='no-course-presence'
  elif ambiguous:reason='multiple-plausible-infields'
  elif outer is None or inner is None:reason='missing-valid-two-boundary-topology'
  else:
   om=polygon_mask(outer,w,h);im=polygon_mask(inner,w,h);outer_area=om.mean();inner_area=im.mean();inside=float(np.logical_and(om,im).sum()/max(1,im.sum()))
   if not .04<=outer_area<=.8 or inner_area<.005 or inner_area/outer_area>.8 or inside<.98:reason='implausible-or-uncontained-regions'
  if reason is None:predictions[case['id']]={'outer':outer,'infield':inner}
  cv2.imwrite(str(a.output/(case['id']+'-classes.png')),classes*100)
  rows.append({'id':case['id'],'frameSHA256':hashlib.sha256(pixels).hexdigest(),'processingMS':(time.perf_counter()-start)*1000,'coursePresence':probability,'accepted':reason is None,'reason':reason})
(a.output/'predictions.json').write_text(json.dumps(predictions,indent=2));(a.output/'inference.json').write_text(json.dumps({'checkpointSHA256':hashlib.sha256(a.checkpoint.read_bytes()).hexdigest(),'inputSize':size,'cases':rows,'labelsRead':False},indent=2))
print(len(rows),'frames,',len(predictions),'accepted')
