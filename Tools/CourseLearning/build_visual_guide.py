#!/usr/bin/env python3
"""Publishable visual evidence from actual run logs + procedural examples ONLY.
Refuses captured/derived frames. Never exports raw training IDs, paths or photos.
Requires matplotlib in the local development environment.
"""
import argparse,hashlib,json
from pathlib import Path
import cv2,numpy as np
import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt
from matplotlib.patches import FancyBboxPatch,FancyArrowPatch,Patch
from geometry import polygon_mask
p=argparse.ArgumentParser();p.add_argument('experiment',type=Path);p.add_argument('output',type=Path);a=p.parse_args();root=a.experiment;dest=a.output/'assets';dest.mkdir(parents=True,exist_ok=True)
BG='#101d27';FG='#e7f1f5';MUTED='#aac1ce';GREEN='#63e0ad';PINK='#f78ade';ORANGE='#ffbd76';BLUE='#79c9f0'
plt.rcParams.update({'figure.facecolor':BG,'axes.facecolor':BG,'text.color':FG,'axes.labelcolor':FG,'xtick.color':MUTED,'ytick.color':MUTED,'axes.edgecolor':'#486171','font.family':'DejaVu Sans','font.size':11,'savefig.facecolor':BG})
def read(path):return json.loads((root/path).read_text())
def save(fig,name):fig.savefig(dest/name,dpi=150,bbox_inches='tight',pad_inches=.22);plt.close(fig)
def public_case(suite,key):
 metadata=read(suite+'/provenance.json');info=next(x for x in metadata['cases'] if x['id']==key)
 if info['kind'] not in ['procedural','procedural-negative'] or 'sourceCase' in info:raise ValueError('Refusing to publish captured/derived media')
 manifest=read(suite+'/manifest.json');case=next(c for c in manifest['cases'] if c['id']==key);raw=(root/suite/case['frame']).read_bytes();head,pixels=raw.split(b'\n',1);_,w,h,_=head.decode().split();w,h=int(w),int(h)
 if hashlib.sha256(pixels).hexdigest()!=info['frameSHA256']:raise ValueError('Procedural provenance mismatch')
 image=np.frombuffer(pixels,np.uint8).reshape(h,w,4)[:,:,[2,1,0]].copy();reference=json.loads((root/suite/case['reference']).read_text())['course'] if case.get('reference') else None
 return image,reference,case

def outline(ax,image,course,color):
 ax.imshow(image);ax.axis('off')
 if course:
  h,w=image.shape[:2]
  for region in ['outer','infield']:
   if course.get(region):
    points=course[region]['points'];points=points+[points[0]];ax.plot([p['x']*w for p in points],[p['y']*h for p in points],color=color,lw=2)

pilot=read('pilot/training.json');long=read('pilot-v2/training.json');presence=read('pilot-v3-presence/training.json');dataset=read('dataset/dataset.json');mined=read('dataset-hard-negatives/dataset.json')
fig,ax=plt.subplots(figsize=(14,6));ax.set_xlim(0,14);ax.set_ylim(0,6);ax.axis('off');fig.suptitle('What we fine-tuned',fontsize=24,fontweight='bold',x=.08,ha='left')
def box(x,y,w,h,title,body,color):
 ax.add_patch(FancyBboxPatch((x,y),w,h,boxstyle='round,pad=.12,rounding_size=.12',facecolor='#1b303d',edgecolor=color,lw=2));ax.text(x+w/2,y+h-.35,title,ha='center',va='top',fontsize=14,fontweight='bold',color=color);ax.text(x+w/2,y+h/2-.2,body,ha='center',va='center',fontsize=11,linespacing=1.6)
box(.2,2.4,3.6,2.2,'Pretrained encoder','MobileNetV3 Small\nImageNet features\nNot pretrained to detect RC courses',BLUE)
box(5,3.5,3.5,1.5,'Segmentation decoder','NEW weights: outside / road / infield',GREEN)
box(5,1.1,3.5,1.5,'Course-presence head','NEW weights: course or no course',ORANGE)
box(10,2.4,3.5,2.2,'Optional EdgeTAM','Pretrained region refinement\nFrozen in this experiment\nNo fine-tuning',PINK)
for end in [(4.9,4.15),(4.9,1.85)]:ax.add_patch(FancyArrowPatch((3.9,3.4),end,arrowstyle='-|>',mutation_scale=18,color=MUTED))
ax.add_patch(FancyArrowPatch((8.7,4.1),(9.85,3.6),arrowstyle='-|>',mutation_scale=18,color=MUTED));ax.text(.2,.3,'NanoTrack and M-LSD were NOT fine-tuned. All new course-model work is a Mac prototype.',color=MUTED,fontsize=12);save(fig,'architecture.png')

image,reference,case=public_case('challenges','procedural-chicane-3');target=cv2.imread(str(root/'dataset/procedural-chicane-3-mask.png'),0);palette=np.zeros((256,3),np.uint8);palette[0]=[26,39,51];palette[1]=[99,224,173];palette[2]=[190,151,244];palette[255]=[190,197,204]
fig,axes=plt.subplots(1,3,figsize=(15,4.9));fig.suptitle('What one supervised training example contains',fontsize=20,fontweight='bold')
axes[0].imshow(image);axes[0].axis('off');axes[0].set_title('1. Procedural input image')
outline(axes[1],image,reference,PINK);axes[1].set_title('2. Known course geometry')
axes[2].imshow(palette[target]);axes[2].axis('off');axes[2].set_title('3. Pixel labels used by the loss')
fig.legend(handles=[Patch(color='#1a2733',label='0 Outside'),Patch(color=GREEN,label='1 Driving surface'),Patch(color='#be97f4',label='2 Infield'),Patch(color='#bec5cc',label='255 Uncertain: ignored')],loc='lower center',ncol=4,frameon=False)
fig.text(.5,.08,'The target is the driving region, not just blue tape. Real examples use reviewed annotations; this example is generated.',ha='center',color=MUTED,fontsize=10);fig.subplots_adjust(bottom=.22,top=.82);save(fig,'labels.png')

fig,(ax,loss)=plt.subplots(1,2,figsize=(14,5.4),gridspec_kw={'width_ratios':[1.7,1]});fig.suptitle('Actual logged training run · 1,200 steps at 192 × 192',fontsize=20,fontweight='bold')
h=long['history'];steps=[r['step'] for r in h];iou=[r['validationDrivingIoU']*100 for r in h];ax.axvspan(0,400,color=BLUE,alpha=.12);ax.axvspan(400,1200,color=GREEN,alpha=.08);ax.plot(steps,iou,color=GREEN,lw=2.5);ax.axvline(400,color=MUTED,ls='--');ax.set(xlim=(0,1250),ylim=(40,100),xlabel='Optimizer step',ylabel='Validation driving-mask IoU (%)');ax.text(200,95,'Encoder frozen',ha='center',color=BLUE);ax.text(800,95,'Last encoder blocks unfrozen',ha='center',color=GREEN);ax.annotate(f'{iou[-1]:.2f}%',(steps[-1],iou[-1]),xytext=(1010,75),arrowprops={'arrowstyle':'->','color':MUTED},fontsize=14);ax.grid(alpha=.15)
loss.plot(steps,[r['trainLoss'] for r in h],color=ORANGE,lw=2);loss.set(xlabel='Optimizer step',ylabel='Training loss (logged batches)');loss.grid(alpha=.15)
fig.text(.5,.015,'Observed validation mask overlap, not independent-course accuracy. First logged point is step 30; no fabricated step-zero score.',ha='center',color=MUTED,fontsize=10);fig.tight_layout(rect=[0,.06,1,.93]);save(fig,'learning-curve.png')

key='negative-rug-1';image,_,_=public_case('challenges',key);before=read('student-v2-stress/predictions.json').get(key);after=read('student-v3-stress/predictions.json').get(key);assert before and after is None
old=next(r for r in read('student-v2-stress/inference.json')['cases'] if r['id']==key);new=next(r for r in read('student-v3-stress/inference.json')['cases'] if r['id']==key)
fig,axes=plt.subplots(1,3,figsize=(15,4.7));fig.suptitle('Hard-negative mining: teach the classifier that a rug is not a course',fontsize=19,fontweight='bold')
axes[0].imshow(image);axes[0].axis('off');axes[0].set_title('Discovery failure: rug')
outline(axes[1],image,before,ORANGE);axes[1].set_title(f'Before: falsely accepted ({old["coursePresence"]:.3f})',color=ORANGE)
outline(axes[2],image,None,GREEN);axes[2].set_title(f'After: rejected ({new["coursePresence"]:.3f})',color=GREEN)
fig.text(.5,.075,'These rug examples were moved into training. This is a training-failure demonstration, NOT a held-out result.',ha='center',color=MUTED,fontsize=11);fig.text(.5,.02,'Only the presence head changed; every geometry weight was verified bitwise unchanged.',ha='center',color=GREEN,fontsize=11);fig.subplots_adjust(bottom=.18,top=.8);save(fig,'hard-negative.png')

base={r['id']:r for r in read('confirmation-baseline/results.json')['cases']};candidate={r['id']:r for r in read('student-v3-refined-confirmation-score/results.json')['cases']};pred=read('student-v3-refined-confirmation/predictions.json');positive=[key for key,r in candidate.items() if 'drivableIoU' in r['score']];positive.sort(key=lambda k:candidate[k]['score']['drivableIoU']-base[k]['score']['drivableIoU']);selected=[positive[0],positive[len(positive)//2],positive[-1]]
fig,axes=plt.subplots(3,3,figsize=(14,9));fig.suptitle('Confirmation examples: worst, median and best overlap improvement',fontsize=18,fontweight='bold')
for i,key in enumerate(selected):
 image,reference,_=public_case('confirmation',key)
 for j,(title,course,color) in enumerate([('Reference',reference,PINK),(f'Previous: {base[key]["score"]["drivableIoU"]:.1%}',base[key].get('proposal'),ORANGE),(f'Prototype: {candidate[key]["score"]["drivableIoU"]:.1%}',pred.get(key),GREEN)]):outline(axes[i,j],image,course,color);axes[i,j].set_title(title,color=color,fontsize=12)
fig.text(.5,.02,'Rows are selected by overlap-change rank, including the largest regression. Outlines: previous detector vs student + frozen EdgeTAM.',ha='center',color=MUTED,fontsize=10);fig.tight_layout(rect=[0,.04,1,.94]);save(fig,'confirmation.png')

examples=[]
for info in read('challenges/provenance.json')['cases']:
 if info['kind']=='procedural' and info['lighting'] in [0,3,6]:examples.append(info['id'])
for info in read('challenges/provenance.json')['cases']:
 if info['kind']=='procedural-negative' and info['lighting']==1:examples.append(info['id'])
fig,axes=plt.subplots(4,6,figsize=(16,7.5));fig.suptitle('Procedural stress cases · layouts, angles, lighting and distractors',fontsize=20,fontweight='bold')
for ax,key in zip(axes.flat,examples):image,_,_=public_case('challenges',key);ax.imshow(image);ax.axis('off');ax.set_title(key.replace('procedural-','').replace('negative-','negative: '),fontsize=8)
fig.tight_layout(rect=[0,0,1,.94]);save(fig,'stress-cases.png')

safe={'schema':1,'scope':'Actual numeric logs; figures contain only verified procedural media. No home footage, raw training IDs or model weights are exported.','seed':long['seed'],'encoderWarmupSteps':400,'fineTuneSteps':800,'batch':6,'inputSize':192,'headLearningRate':.001,'encoderLearningRate':.00003,'loss':'weighted cross entropy + 0.5*(road Dice loss + infield Dice loss) + 0.2*presence BCE','initialSplit':{s:sum(r['split']==s for r in dataset['samples']) for s in ['train','validation','test']},'afterHardNegativeMiningSplit':{s:sum(r['split']==s for r in mined['samples']) for s in ['train','validation','test']},'longRunHistory':h,'pilotHistory':pilot['history'],'presenceHistory':presence['history'],'geometryWeightsBitwiseUnchanged':presence['geometryWeightsBitwiseUnchanged'],'testLabelsLoadedByTraining':long['testLabelsLoaded'],'realCourseCount':long['realCourseCount'],'confirmationExamples':selected,'sourceLogSHA256':{name:hashlib.sha256((root/name).read_bytes()).hexdigest() for name in ['pilot/training.json','pilot-v2/training.json','pilot-v3-presence/training.json']}}
(a.output/'training-evidence.json').write_text(json.dumps(safe,indent=2)+'\n');print('Generated six publishable figures and sanitized numeric training evidence')
