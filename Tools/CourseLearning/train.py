#!/usr/bin/env python3
"""Bounded, reproducible local transfer learning. Test labels are never loaded.
Warm up a decoder on a frozen ImageNet encoder, then fine-tune its last blocks.
"""
import argparse,hashlib,json,random,time
from pathlib import Path
import cv2,numpy as np,torch
from torch.nn import functional as F
from model import CourseNet
p=argparse.ArgumentParser();p.add_argument('dataset',type=Path);p.add_argument('output',type=Path);p.add_argument('--steps',type=int,default=240);p.add_argument('--batch',type=int,default=6);p.add_argument('--size',type=int,default=160);p.add_argument('--seed',type=int,default=2501);p.add_argument('--allow-single-course-lesson',action='store_true');a=p.parse_args()
if not 1<=a.steps<=5000 or not 1<=a.batch<=12 or a.size not in [128,160,192,256]:raise ValueError('Bounded run limits')
metadata=json.loads(a.dataset.read_text())
if metadata['realCourseCount']<3 and not a.allow_single_course_lesson:raise ValueError('Need >=3 independent real courses, or explicitly opt into a single-course educational experiment; not a release candidate.')
np.random.seed(a.seed);random.seed(a.seed);torch.manual_seed(a.seed);torch.set_num_threads(4);rng=np.random.default_rng(a.seed);a.output.mkdir(parents=True,exist_ok=True)
root=a.dataset.parent
# Explicit filter happens BEFORE opening images or labels. No test-label reads.
train_rows=[r for r in metadata['samples'] if r['split']=='train'];val_rows=[r for r in metadata['samples'] if r['split']=='validation']
if not train_rows or not val_rows:raise ValueError('Train and grouped validation required')
def load(row):
 image=cv2.cvtColor(cv2.imread(str(root/row['image'])),cv2.COLOR_BGR2RGB);mask=cv2.imread(str(root/row['mask']),0)
 return cv2.resize(image,(a.size,a.size),interpolation=cv2.INTER_AREA),cv2.resize(mask,(a.size,a.size),interpolation=cv2.INTER_NEAREST)
training=[load(r) for r in train_rows];validation=[load(r) for r in val_rows]
def augment(image,mask):
 image=image.copy();mask=mask.copy()
 if rng.random()<.5:image=image[:,::-1].copy();mask=mask[:,::-1].copy()
 matrix=cv2.getRotationMatrix2D((a.size/2,a.size/2),float(rng.uniform(-18,18)),float(rng.uniform(.8,1.1)));matrix[:,2]+=rng.uniform(-.07,.07,2)*a.size
 image=cv2.warpAffine(image,matrix,(a.size,a.size),borderMode=cv2.BORDER_REFLECT_101);mask=cv2.warpAffine(mask,matrix,(a.size,a.size),flags=cv2.INTER_NEAREST,borderValue=255)
 image=np.clip(image.astype(np.float32)*rng.uniform(.6,1.35)*rng.uniform(.85,1.15,(1,1,3))+rng.normal(0,2,image.shape),0,255).astype(np.uint8)
 return image,mask
net=CourseNet();net.freeze();optimizer=torch.optim.AdamW([{'params':[p for n,p in net.named_parameters() if not n.startswith('encoder.')],'lr':.001},{'params':net.encoder.parameters(),'lr':.00003}],weight_decay=.0001)
weights=torch.tensor([1.,2.,2.]);history=[];best=-float('inf');start=time.perf_counter()
def loss_fn(logits,presence,targets):
 loss=F.cross_entropy(logits,targets,weight=weights,ignore_index=255);valid=targets!=255;prob=logits.softmax(1);dice=[]
 for cls in [1,2]:
  pred=prob[:,cls]*valid;truth=(targets==cls).float();dice.append(1-(2*(pred*truth).sum()+1)/(pred.sum()+truth.sum()+1))
 return loss+.5*sum(dice)+.2*F.binary_cross_entropy_with_logits(presence,((targets==1)|(targets==2)).flatten(1).any(1).float())
for step in range(1,a.steps+1):
 unfreeze=step>max(10,a.steps//3);net.train();net.freeze(unfreeze)
 examples=[augment(*training[int(rng.integers(len(training)))]) for _ in range(a.batch)]
 images=torch.from_numpy(np.stack([x.transpose(2,0,1) for x,y in examples])).float()/255;targets=torch.from_numpy(np.stack([y for x,y in examples]).astype(np.int64))
 optimizer.zero_grad(set_to_none=True);logits,presence=net(images);loss=loss_fn(logits,presence,targets);loss.backward();torch.nn.utils.clip_grad_norm_(net.parameters(),5);optimizer.step()
 if step%30==0 or step==a.steps:
  net.eval();ious=[];negative=[]
  with torch.inference_mode():
   for image,target in validation:
    logits,presence=net(torch.from_numpy(image.transpose(2,0,1)[None].copy()).float()/255);pred=logits.argmax(1)[0].numpy();valid=target!=255;truth=(target==1)&valid;road=(pred==1)&valid;has=bool(np.any((target==1)|(target==2)))
    if has:ious.append(float(np.logical_and(truth,road).sum()/max(1,np.logical_or(truth,road).sum())))
    else:negative.append(bool(presence.sigmoid().item()>=.5 and np.mean(pred>0)>.04))
  metric=float(np.mean(ious)) if ious else 0;fp=sum(negative)/max(1,len(negative));selection=metric-fp
  row={'step':step,'trainLoss':float(loss),'validationDrivingIoU':metric,'validationFalseCourseRate':fp,'unfrozenLastBlocks':unfreeze,'wallSeconds':time.perf_counter()-start};history.append(row);print(json.dumps(row),flush=True)
  if selection>best:
   best=selection;torch.save({'state':net.state_dict(),'step':step,'size':a.size,'seed':a.seed,'datasetSHA256':hashlib.sha256(a.dataset.read_bytes()).hexdigest(),'selection':row,'warning':metadata['warning'],'pretraining':'torchvision MobileNetV3 Small ImageNet1K V1'},a.output/'best.pt')
(a.output/'training.json').write_text(json.dumps({'seed':a.seed,'torch':torch.__version__,'trainIDs':[r['id'] for r in train_rows],'validationIDs':[r['id'] for r in val_rows],'testLabelsLoaded':False,'realCourseCount':metadata['realCourseCount'],'educationalSingleCourse':metadata['realCourseCount']<3,'history':history},indent=2))
