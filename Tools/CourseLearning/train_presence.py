#!/usr/bin/env python3
"""Hard-negative fine-tuning with bitwise-frozen geometry weights.
Newly mined discovery failures become training data explicitly; do not call them
a held-out result afterward. Test images/masks are never loaded here.
"""
import argparse,hashlib,json,time
from pathlib import Path
import cv2,numpy as np,torch
from torch.nn import functional as F
from model import CourseNet
p=argparse.ArgumentParser();p.add_argument('dataset',type=Path);p.add_argument('checkpoint',type=Path);p.add_argument('output',type=Path);p.add_argument('--steps',type=int,default=180);a=p.parse_args()
if not 20<=a.steps<=1000:raise ValueError('Bounded steps')
torch.set_num_threads(4);torch.manual_seed(2502);rng=np.random.default_rng(2502);data=json.loads(a.dataset.read_text());root=a.dataset.parent;checkpoint=torch.load(a.checkpoint,map_location='cpu',weights_only=False);size=checkpoint['size'];net=CourseNet(pretrained=False);net.load_state_dict(checkpoint['state']);net.eval()
for param in net.parameters():param.requires_grad=False
for param in net.presence.parameters():param.requires_grad=True
frozen={k:v.clone() for k,v in net.state_dict().items() if not k.startswith('presence.')}
def load(split):
 result=[]
 for row in data['samples']:
  if row['split']!=split:continue
  image=cv2.resize(cv2.cvtColor(cv2.imread(str(root/row['image'])),cv2.COLOR_BGR2RGB),(size,size),interpolation=cv2.INTER_AREA);mask=cv2.imread(str(root/row['mask']),0);label=float(np.any((mask==1)|(mask==2)));result.append((image,label,row['id']))
 return result
train=load('train');validation=load('validation');positive=[r for r in train if r[1]];negative=[r for r in train if not r[1]]
if not positive or not negative:raise ValueError('Both positive and hard-negative data required')
optimizer=torch.optim.Adam(net.presence.parameters(),lr=.003);a.output.mkdir(parents=True,exist_ok=True);best=-1;history=[];start=time.perf_counter()
def metrics(samples):
 tp=tn=fp=fn=0;probs=[]
 with torch.inference_mode():
  for image,label,key in samples:
   _,p=net(torch.from_numpy(image.transpose(2,0,1)[None].copy()).float()/255);pred=p.sigmoid().item()>=.5
   tp+=bool(pred and label);tn+=bool(not pred and not label);fp+=bool(pred and not label);fn+=bool(not pred and label)
 return {'tp':tp,'tn':tn,'fp':fp,'fn':fn,'recall':tp/max(1,tp+fn),'specificity':tn/max(1,tn+fp)}
for step in range(1,a.steps+1):
 batch=[];labels=[]
 for pool in [positive,negative]:
  for _ in range(4):
   image,label,_=pool[int(rng.integers(len(pool)))];image=image.copy()
   if rng.random()<.5:image=image[:,::-1].copy()
   image=np.clip(image.astype(float)*rng.uniform(.75,1.25)*rng.uniform(.9,1.1,(1,1,3)),0,255).astype(np.float32)
   batch.append(image.transpose(2,0,1));labels.append(label)
 optimizer.zero_grad(set_to_none=True);_,logit=net(torch.from_numpy(np.stack(batch))/255);loss=F.binary_cross_entropy_with_logits(logit,torch.tensor(labels));loss.backward();optimizer.step()
 if step%30==0 or step==a.steps:
  val=metrics(validation);tr=metrics(train);row={'step':step,'loss':loss.item(),'validation':val,'training':tr,'wallSeconds':time.perf_counter()-start};history.append(row);print(json.dumps(row),flush=True)
  score=(val['recall']+val['specificity'])/2-.1*tr['fp']/max(1,tr['fp']+tr['tn'])
  if val['recall']>=.95 and score>best:
   best=score;checkpoint['state']=net.state_dict();checkpoint['presenceFineTune']={'datasetSHA256':hashlib.sha256(a.dataset.read_bytes()).hexdigest(),'selection':row};torch.save(checkpoint,a.output/'best.pt')
if not all(torch.equal(v,net.state_dict()[k]) for k,v in frozen.items()):raise ValueError('Geometry weights changed')
(a.output/'training.json').write_text(json.dumps({'history':history,'geometryWeightsBitwiseUnchanged':True,'minedNegativeGroups':data.get('minedNegativeGroups',[]),'testLabelsLoaded':False,'inputCheckpointSHA256':hashlib.sha256(a.checkpoint.read_bytes()).hexdigest()},indent=2))
if best<0:raise ValueError('No checkpoint met validation recall; do not deploy')
