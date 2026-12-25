#!/usr/bin/env python3
"""Select a unique supported finite cross-lane bridge from M-LSD segments.
Only model evidence and automatic boundary proposals enter selection; no labels.
"""
import argparse,copy,json,math
from pathlib import Path
import numpy as np
p=argparse.ArgumentParser();p.add_argument('segments',type=Path);p.add_argument('baseline',type=Path);p.add_argument('output',type=Path);a=p.parse_args()
def cross(a,b):return float(a[0]*b[1]-a[1]*b[0])
def xy(p,scale):return np.array([p['x'],p['y']])*scale
def transverse(p,d,poly):
 # Same corner protection as the shipping gate validator: an adjacent parallel
 # border cannot become a finish strip just because another edge intersects it.
 for v,z in zip(poly,np.roll(poly,-1,axis=0)):
  e=z-v;length=np.linalg.norm(e)
  if length<1e-6:return False
  t=np.clip(np.dot(p-v,e)/(length*length),0,1)
  if np.linalg.norm(p-v-t*e)<=6 and abs(cross(d,e))/length<.35:return False
 return True

def inside(p,poly):
 result=False
 for v,z in zip(poly,np.roll(poly,-1,axis=0)):
  if (v[1]>p[1])!=(z[1]>p[1]) and p[0]<(z[0]-v[0])*(p[1]-v[1])/(z[1]-v[1])+v[0]:result=not result
 return result

def hits(origin,d,poly):
 found=[]
 for v,z in zip(poly,np.roll(poly,-1,axis=0)):
  e=z-v;den=cross(d,e)
  if abs(den)<1e-9:continue
  t=cross(v-origin,e)/den;u=cross(v-origin,d)/den
  if 0<=u<=1:found.append((t,abs(cross(d,e))/max(1e-6,np.linalg.norm(e))))
 return found
payload=json.loads(a.baseline.read_text())
base={r['id']:r for r in payload['cases']} if 'cases' in payload else {k:{'proposal':v} for k,v in payload.items()}
predictions={};debug={}
for row in json.loads(a.segments.read_text())['cases']:
 prior=base.get(row['id'],{}).get('proposal')
 if not prior:continue
 course={k:copy.deepcopy(prior[k]) for k in ['outer','infield','startFinish'] if k in prior};predictions[row['id']]=course
 if 'outer' not in course or 'infield' not in course or course.get('startFinish') is not None:continue
 scale=np.array([row['width'],row['height']]);outer=np.array([xy(p,scale) for p in course['outer']['points']]);inner=np.array([xy(p,scale) for p in course['infield']['points']]);candidates=[]
 for seg in row['segments']:
  if seg['score']<.1:continue
  s=xy(seg['a'],scale);e=xy(seg['b'],scale);length=float(np.linalg.norm(e-s))
  if length<12:continue
  d=(e-s)/length;mid=(s+e)/2
  for ta,at in hits(mid,d,outer):
   for tb,bt in hits(mid,d,inner):
    lo,hi=sorted([ta,tb]);bridge=hi-lo
    if ta*tb>=0 or bridge<12 or bridge>max(scale)*.5 or min(at,bt)<.35:continue
    # A proposed segment must itself span the lane; do not extend distant marks.
    overlap=max(0,min(hi,length/2)-max(lo,-length/2))
    if overlap/bridge<.8 or max(abs(lo),abs(hi))>length/2+6:continue
    if not transverse(mid+ta*d,d,outer) or not transverse(mid+tb*d,d,inner):continue
    trim=min(6,bridge*.15)
    samples=[mid+t*d for t in np.linspace(lo+trim,hi-trim,max(8,int(bridge)))]
    if sum(inside(p,outer) and not inside(p,inner) for p in samples)/len(samples)<.95:continue
    aa=(mid+ta*d)/scale;bb=(mid+tb*d)/scale
    line={'a':dict(zip(['x','y'],aa)),'b':dict(zip(['x','y'],bb))}
    candidates.append({'line':line,'score':seg['score'],'coverage':overlap/bridge})
 candidates.sort(key=lambda c:c['score']*c['coverage'],reverse=True)
 def separation(x,y):
  return min(max(np.linalg.norm(xy(x['a'],scale)-xy(y['a'],scale)),np.linalg.norm(xy(x['b'],scale)-xy(y['b'],scale))),max(np.linalg.norm(xy(x['a'],scale)-xy(y['b'],scale)),np.linalg.norm(xy(x['b'],scale)-xy(y['a'],scale))))
 if candidates and not any(separation(candidates[0]['line'],c['line'])>8 for c in candidates[1:] if c['score']>=candidates[0]['score']*.65):course['startFinish']=candidates[0]['line']
 debug[row['id']]=candidates
# JSON numeric types are ordinary floats after normalized endpoint construction.
a.output.write_text(json.dumps(predictions,indent=2));a.output.with_suffix('.candidates.json').write_text(json.dumps(debug,indent=2))
print('selected',sum('startFinish' in c for c in predictions.values()),'gates')
