#!/usr/bin/env python3
"""Self-contained local review gallery; embeds private frames, never upload it."""
import argparse,base64,hashlib,html,json,statistics
from pathlib import Path
import cv2,numpy as np
p=argparse.ArgumentParser();p.add_argument('output',type=Path);p.add_argument('--suite',nargs=5,action='append',metavar=('NAME','MANIFEST','BASELINE','CANDIDATE','PREDICTIONS'),required=True);p.add_argument('--training',type=Path);p.add_argument('--dataset',type=Path);a=p.parse_args();a.output.mkdir(parents=True,exist_ok=True)
def summary(rows):
 pos=[r['score'] for r in rows if 'drivableIoU' in r['score']];neg=[r['score'] for r in rows if 'drivableIoU' not in r['score']]
 return {'positive':len(pos),'detected':sum(s['detected'] for s in pos),'drivingIoU':statistics.mean(s['drivableIoU'] for s in pos) if pos else None,'falseCourses':sum(s['falsePositive'] for s in neg),'negative':len(neg),'correctGates':sum(s.get('gateEndpointPixels',999)<=10 and s.get('gateAngleDegrees',999)<=15 for s in pos),'incorrectGates':sum(s['gateDetected'] and (not s['gateExpected'] or s.get('gateEndpointPixels',999)>10 or s.get('gateAngleDegrees',999)>15) for s in pos+neg)}
cards=[];summaries=[];provenance={}
membership={r['pixelSHA256']:r['split'] for r in json.loads(a.dataset.read_text())['samples']} if a.dataset else {}
for name,m,b,c,pred in a.suite:
 manifest=Path(m);source=json.loads(manifest.read_text());base=json.loads(Path(b).read_text());candidate=json.loads(Path(c).read_text());predictions=json.loads(Path(pred).read_text());br={r['id']:r for r in base['cases']};cr={r['id']:r for r in candidate['cases']}
 if base['manifestSHA256']!=candidate['manifestSHA256'] or br.keys()!=cr.keys():raise ValueError('Scored inputs differ')
 summaries.append({'suite':name,'baseline':summary(base['cases']),'student':summary(candidate['cases']),'byModelPartition':{partition:{'baseline':summary([r for r in base['cases'] if membership.get(r['frameSHA256'],'not-in-training-dataset')==partition]),'student':summary([r for r in candidate['cases'] if membership.get(r['frameSHA256'],'not-in-training-dataset')==partition])} for partition in ['train','validation','test','not-in-training-dataset']},'bySplit':{split:{'baseline':summary([r for r in base['cases'] if r['split']==split]),'student':summary([r for r in candidate['cases'] if r['split']==split])} for split in ['development','heldout']}})
 for path in [manifest,Path(b),Path(c),Path(pred)]:provenance[str(path.resolve())]=hashlib.sha256(path.read_bytes()).hexdigest()
 for case in source['cases']:
  key=case['id'];old,new=br[key],cr[key]
  if old['frameSHA256']!=new['frameSHA256'] or old.get('referenceSHA256')!=new.get('referenceSHA256'):raise ValueError('Pixels or labels differ')
  blob=(manifest.parent/case['frame']).read_bytes();header,pixels=blob.split(b'\n',1);_,w,h,_=header.decode().split();w,h=int(w),int(h);image=np.frombuffer(pixels,np.uint8).reshape(h,w,4)[:,:,:3];ok,encoded=cv2.imencode('.jpg',image,[cv2.IMWRITE_JPEG_QUALITY,75]);assert ok
  ref=json.loads((manifest.parent/case['reference']).read_text())['course'] if case.get('reference') else None
  oldscore=old['score'];score=new['score'];delta=score.get('drivableIoU',0)-oldscore.get('drivableIoU',0)
  cards.append({'id':key,'suite':name,'session':case['session'],'split':membership.get(old['frameSHA256'],'not-in-training-dataset'),'sourceSplit':case['split'],'image':'data:image/jpeg;base64,'+base64.b64encode(encoded).decode(),'w':w,'h':h,'reference':ref,'baseline':old.get('proposal'),'student':predictions.get(key),'before':oldscore,'after':score,'delta':delta,'ignored':case.get('ignored',[])})
def static_shape(course,color,case):
 if not course:return ''
 result=''
 for key in ['outer','infield']:
  if course.get(key):
   points=' '.join(str(p['x']*case['w'])+','+str(p['y']*case['h']) for p in course[key]['points'])
   result+='<polygon points="'+points+'" fill="none" stroke="'+color+'" stroke-width="2"/>'
 return result
initial=next((c for c in cards if 'Fresh-confirmation' in c['suite']),cards[0])
image='<image href="'+initial['image']+'" width="'+str(initial['w'])+'" height="'+str(initial['h'])+'"/>'
for key,color in [('reference','#ff80df'),('baseline','#ffb763'),('student','#59eda4')]:image+=static_shape(initial[key],color,initial)
page=Path(__file__).with_name('comparison.html').read_text()
replacements={'__INITIAL_SUITE__':html.escape(initial['suite']),'__INITIAL_TITLE__':html.escape(initial['id']),'__INITIAL_BOX__':'0 0 '+str(initial['w'])+' '+str(initial['h']),'__INITIAL_VIEW__':image,'__INITIAL_METRICS__':'Static preview. Open through localhost for frame selection and toggles.','__DATA__':json.dumps({'cases':cards,'summary':summaries,'training':json.loads(a.training.read_text()) if a.training else None},separators=(',',':')).replace('<','\\u003c')}
for key,value in replacements.items():page=page.replace(key,value)
(a.output/'index.html').write_text(page);(a.output/'summary.json').write_text(json.dumps({'suites':summaries,'sourceHashes':provenance},indent=2));print('Wrote',len(cards),'private review cases to',a.output/'index.html')
