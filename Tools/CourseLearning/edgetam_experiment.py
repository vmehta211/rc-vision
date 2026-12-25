#!/usr/bin/env python3
"""Local EdgeTAM region-refinement experiment. Inference never opens labels.
Automatic prompts come exclusively from baseline contours. Scores use the
independent Swift TrackBenchmark afterward, never to choose a mask.
"""
import argparse,hashlib,json,sys,time
from pathlib import Path
import cv2,numpy as np,torch
from geometry import polygon_from_mask,polygon_mask
p=argparse.ArgumentParser();p.add_argument('manifest',type=Path);p.add_argument('baseline',type=Path);p.add_argument('upstream',type=Path);p.add_argument('output',type=Path);p.add_argument('--case');p.add_argument('--mode',choices=['mask','points','combined'],default='combined');a=p.parse_args()
sys.path.insert(0,str(a.upstream.resolve()))
import sam2.modeling.backbones.timm as backbone
create=backbone.create_model
# The full checkpoint already includes backbone weights; skip redundant ImageNet download.
backbone.create_model=lambda *args,**kw:create(*args,**dict(kw,pretrained=False))
from sam2.build_sam import build_sam2
from sam2.sam2_image_predictor import SAM2ImagePredictor
torch.set_num_threads(4)
checkpoint=a.upstream/'checkpoints/edgetam.pt'
model=build_sam2('configs/edgetam.yaml',str(checkpoint),device='cpu',apply_postprocessing=False)
predictor=SAM2ImagePredictor(model)
payload=json.loads(a.baseline.read_text())
baseline={r['id']:r for r in payload['cases']} if 'cases' in payload else {k:{'proposal':v} for k,v in payload.items()}
predictions={};rows=[]
a.output.mkdir(parents=True,exist_ok=True)
mask=polygon_mask

def prompts(region):
 # Greedy spread of deep interior/exterior points, derived from proposal only.
 coords=[];labels=[]
 for value in [1,0]:
  distances=cv2.distanceTransform((region==value).astype(np.uint8),cv2.DIST_L2,5)
  for _ in range(4):
   _,maximum,_,(x,y)=cv2.minMaxLoc(distances)
   if maximum<6:break
   coords.append([x,y]);labels.append(value)
   cv2.circle(distances,(x,y),max(16,int(min(region.shape)*.13)),0,-1)
 return np.array(coords,np.float32),np.array(labels,np.int32)


with torch.inference_mode():
 for case in json.loads(a.manifest.read_text())['cases']:
  if a.case and case['id']!=a.case:continue
  prior=baseline.get(case['id'],{}).get('proposal')
  if not prior:continue
  blob=(a.manifest.parent/case['frame']).read_bytes();header,pixels=blob.split(b'\n',1);_,w,h,pts=header.decode().split();w,h=int(w),int(h)
  image=np.frombuffer(pixels,np.uint8).reshape(h,w,4)[:,:,[2,1,0]]
  start=time.perf_counter();predictor.set_image(image);course={k:prior[k] for k in ['outer','infield','startFinish'] if k in prior};parts=[]
  for kind in ['outer','infield']:
   if kind not in course:continue
   region=mask(course[kind],w,h);points,labels=prompts(region)
   logits=cv2.resize(region.astype(np.float32),(256,256),interpolation=cv2.INTER_LINEAR)*8-4
   masks,scores,_=predictor.predict(point_coords=points if a.mode!='mask' else None,point_labels=labels if a.mode!='mask' else None,mask_input=logits[None] if a.mode!='points' else None,multimask_output=True)
   # Predictor's own confidence ranks proposals; reference geometry is unavailable here.
   choice=int(np.argmax(scores));selected=masks[choice]
   course[kind]=polygon_from_mask(selected) or course[kind];cv2.imwrite(str(a.output/(case['id']+'-'+kind+'.png')),selected.astype(np.uint8)*255)
   parts.append({'region':kind,'predictedIoU':float(scores[choice]),'initialMaskAgreement':float(np.logical_and(region,selected).sum()/max(1,np.logical_or(region,selected).sum()))})
  predictions[case['id']]=course
  rows.append({'id':case['id'],'frameSHA256':hashlib.sha256(pixels).hexdigest(),'processingMS':(time.perf_counter()-start)*1000,'regions':parts})
  print(case['id'],parts,flush=True)
(a.output/'predictions.json').write_text(json.dumps(predictions,indent=2))
(a.output/'inference.json').write_text(json.dumps({'checkpointSHA256':hashlib.sha256(checkpoint.read_bytes()).hexdigest(),'mode':a.mode,'torch':torch.__version__,'cases':rows},indent=2))
