#!/usr/bin/env python3
"""Experimental M-LSD + locally learned ribbon evidence. Mac only; no label reads.
A finish stripe must match a coherent observed border family, not arbitrary room
lines. This is an evidence heuristic, not a semantic finish-stripe classifier.
"""
import argparse,copy,json,math
from pathlib import Path
import cv2,numpy as np
from geometry import polygon_mask
p=argparse.ArgumentParser();p.add_argument('manifest',type=Path);p.add_argument('courses',type=Path);p.add_argument('segments',type=Path);p.add_argument('output',type=Path);a=p.parse_args();a.output.mkdir(parents=True,exist_ok=True)
courses=json.loads(a.courses.read_text());evidence={r['id']:r for r in json.loads(a.segments.read_text())['cases']};predictions=copy.deepcopy(courses);diagnostics=[]
def cross(a,b):return float(a[0]*b[1]-a[1]*b[0])
def xy(p,scale):return np.array([p['x'],p['y']])*scale
def hits(origin,d,poly):
 found=[]
 for v,z in zip(poly,np.roll(poly,-1,axis=0)):
  e=z-v;den=cross(d,e)
  if abs(den)<1e-8:continue
  t=cross(v-origin,e)/den;u=cross(v-origin,d)/den
  if 0<=u<=1:found.append((t,abs(den)/max(1e-6,np.linalg.norm(e))))
 return found
for case in json.loads(a.manifest.read_text())['cases']:
 key=case['id'];course=predictions.get(key)
 if not course or not course.get('outer') or not course.get('infield') or key not in evidence:continue
 course.pop('startFinish',None)
 blob=(a.manifest.parent/case['frame']).read_bytes();header,pixels=blob.split(b'\n',1);_,w,h,_=header.decode().split();w,h=int(w),int(h);scale=np.array([w,h]);rgb=np.frombuffer(pixels,np.uint8).reshape(h,w,4)[:,:,[2,1,0]].astype(np.float32)/255
 local=cv2.GaussianBlur(rgb,(0,0),12);features=np.clip(rgb/np.maximum(.08,local),0,3);contrast=np.linalg.norm(features-1,axis=2)
 border=np.zeros((h,w),np.uint8)
 for region in ['outer','infield']:cv2.polylines(border,[np.array([xy(p,scale) for p in course[region]['points']],np.int32)],True,1,14)
 sample=features[(border>0)&(contrast>.2)];selected=[];centers=[]
 if len(sample)>=64:
  sample=sample[::max(1,len(sample)//2048)][:2048].copy();cv2.setRNGSeed(2501)
  _,_,centers=cv2.kmeans(sample,6,None,(cv2.TERM_CRITERIA_EPS|cv2.TERM_CRITERIA_MAX_ITER,30,.01),1,cv2.KMEANS_PP_CENTERS)
  # A family must be seen around a substantial fraction of observed contour samples.
  anchors=[]
  for region in ['outer','infield']:
   poly=np.array([xy(p,scale) for p in course[region]['points']])
   for v,z in zip(poly,np.roll(poly,-1,axis=0)):
    for t in np.linspace(0,1,max(2,int(np.linalg.norm(z-v)/8)),endpoint=False):anchors.append(v+(z-v)*t)
  masks=[]
  for center in centers:
   hit=(np.linalg.norm(features-center,axis=2)<.25)&(contrast>.2);near=cv2.dilate(hit.astype(np.uint8),np.ones((13,13),np.uint8));count=sum(bool(near[min(h-1,max(0,int(y))),min(w-1,max(0,int(x)))]) for x,y in anchors)
   if count/max(1,len(anchors))>=.22 and np.linalg.norm(center-1)>.25:selected.append(center);masks.append(hit)
  ribbon=np.any(masks,axis=0).astype(np.uint8) if masks else np.zeros((h,w),np.uint8)
 else:ribbon=np.zeros((h,w),np.uint8)
 supported=cv2.dilate(ribbon,np.ones((5,5),np.uint8));outer=np.array([xy(p,scale) for p in course['outer']['points']]);inner=np.array([xy(p,scale) for p in course['infield']['points']]);om=polygon_mask(course['outer'],w,h);im=polygon_mask(course['infield'],w,h);candidates=[]
 for seg in evidence[key]['segments']:
  if seg['score']<.1:continue
  s=xy(seg['a'],scale);e=xy(seg['b'],scale);length=np.linalg.norm(e-s)
  if length<12:continue
  d=(e-s)/length;mid=(s+e)/2
  for ta,at in hits(mid,d,outer):
   for tb,bt in hits(mid,d,inner):
    lo,hi=sorted([ta,tb]);bridge=hi-lo
    if ta*tb>=0 or bridge<12 or bridge>max(scale)*.5 or min(at,bt)<.35:continue
    overlap=max(0,min(hi,length/2)-max(lo,-length/2))
    if overlap/bridge<.8 or max(abs(lo),abs(hi))>length/2+6:continue
    trim=min(6,bridge*.15);positions=np.array([mid+t*d for t in np.linspace(lo+trim,hi-trim,max(8,int(bridge)))]);xx=np.clip(np.round(positions[:,0]).astype(int),0,w-1);yy=np.clip(np.round(positions[:,1]).astype(int),0,h-1)
    lane=np.mean((om[yy,xx]>0)&(im[yy,xx]==0));support=np.mean(supported[yy,xx]>0);gap=longest=0
    for hit in supported[yy,xx]:
     gap=0 if hit else gap+1;longest=max(longest,gap)
    if lane<.95 or support<.82 or longest>4:continue
    aa=(mid+ta*d)/scale;bb=(mid+tb*d)/scale;line={'a':dict(zip(['x','y'],aa)),'b':dict(zip(['x','y'],bb))};candidates.append({'line':line,'score':seg['score'],'support':float(support)})
 candidates.sort(key=lambda c:c['score']*c['support'],reverse=True)
 def separation(x,y):return min(max(np.linalg.norm(xy(x['a'],scale)-xy(y['a'],scale)),np.linalg.norm(xy(x['b'],scale)-xy(y['b'],scale))),max(np.linalg.norm(xy(x['a'],scale)-xy(y['b'],scale)),np.linalg.norm(xy(x['b'],scale)-xy(y['a'],scale))))
 if candidates and not any(separation(candidates[0]['line'],c['line'])>8 for c in candidates[1:] if c['score']>=candidates[0]['score']*.65):course['startFinish']=candidates[0]['line']
 cv2.imwrite(str(a.output/(key+'-ribbon.png')),ribbon*255);diagnostics.append({'id':key,'families':[c.tolist() for c in selected],'candidates':candidates,'accepted':course.get('startFinish') is not None})
(a.output/'predictions.json').write_text(json.dumps(predictions,indent=2));(a.output/'diagnostics.json').write_text(json.dumps(diagnostics,indent=2));print('Accepted',sum(c.get('startFinish') is not None for c in predictions.values()),'gates')
