#!/usr/bin/env python3
"""Create local segmentation masks and group-safe splits from scored course labels.
0=outside, 1=driving surface, 2=infield, 255=uncertain/ignored. Never auto-label
real images from a model prediction. Keep output under ignored edit/.
"""
import argparse,hashlib,json
from pathlib import Path
import cv2,numpy as np
from geometry import polygon_mask,valid_polygon
p=argparse.ArgumentParser();p.add_argument('output',type=Path);p.add_argument('manifests',type=Path,nargs='+');p.add_argument('--mine-negative-group',action='append',default=[]);p.add_argument('--validation-group',action='append',default=[]);p.add_argument('--validation-course');a=p.parse_args();a.output.mkdir(parents=True,exist_ok=True)
entries=[]
for manifest in a.manifests:
 payload=json.loads(manifest.read_text())
 for case in payload['cases']:entries.append((manifest,case))
# Entire session/layout groups, never randomly split neighboring video frames.
real_development=sorted({case['session'] for _,case in entries if not case['session'].startswith(('procedural-','negative-','synthetic-')) and case['split']=='development'})
validation_session=real_development[-1] if real_development else None
session_course={case['session']:case.get('courseID','one-home-layout') for _,case in entries if case.get('reference') and not case['session'].startswith(('procedural-','negative-','synthetic-'))}
real_courses=set(session_course.values())
development_courses=sorted({session_course[case['session']] for _,case in entries if case['session'] in session_course and case['split']=='development'})
validation_course=a.validation_course or (development_courses[-1] if len(real_courses)>1 and development_courses else None)
rows=[];seen={};groups={};course_splits={}
for manifest,case in entries:
 session=case['session'];procedural=session.startswith(('procedural-','negative-','synthetic-'))
 split='test' if case['split']=='heldout' else ('validation' if session==validation_session or session=='procedural-layout-offset-island' else 'train')
 if validation_course and session in session_course:
  split='test' if case['split']=='heldout' else ('validation' if session_course[session]==validation_course else 'train')
 if len(real_courses)>1 and session in session_course:
  previous=course_splits.setdefault(session_course[session],split)
  if previous!=split:raise ValueError('Course leaks across partitions: '+session_course[session])
 if session in a.mine_negative_group:
  if case.get('reference'):raise ValueError('Hard-negative mining requires an explicitly negative case')
  split='train'
 if session in a.validation_group:split='validation'
 old=groups.setdefault(session,split)
 if old!=split:raise ValueError('Group leakage: '+session)
 raw=(manifest.parent/case['frame']).read_bytes();header,pixels=raw.split(b'\n',1);_,w,h,_=header.decode().split();w,h=int(w),int(h)
 if not 16<=w<=640 or not 16<=h<=640 or len(pixels)!=w*h*4:raise ValueError('Invalid packed frame')
 digest=hashlib.sha256(pixels).hexdigest()
 if digest in seen:
  if seen[digest]!=split:raise ValueError('Pixel leakage across splits: '+case['id'])
  continue
 seen[digest]=split
 image=np.frombuffer(pixels,np.uint8).reshape(h,w,4)[:,:,[2,1,0]];target=np.zeros((h,w),np.uint8)
 label_hash=None
 if case.get('reference'):
  blob=(manifest.parent/case['reference']).read_bytes();label_hash=hashlib.sha256(blob).hexdigest();course=json.loads(blob)['course']
  if not valid_polygon(course['outer']) or course.get('infield') and not valid_polygon(course['infield']):raise ValueError('Invalid reference polygon: '+case['id'])
  target[polygon_mask(course['outer'],w,h)>0]=1
  if course.get('infield'):target[polygon_mask(course['infield'],w,h)>0]=2
 for ignored in case.get('ignored',[]):target[polygon_mask(ignored,w,h)>0]=255
 key=case['id'];image_name=key+'-image.png';mask_name=key+'-mask.png'
 if any(r['id']==key for r in rows):raise ValueError('Duplicate case ID')
 cv2.imwrite(str(a.output/image_name),cv2.cvtColor(image,cv2.COLOR_RGB2BGR));cv2.imwrite(str(a.output/mask_name),target)
 rows.append({'id':key,'group':session,'split':split,'image':image_name,'mask':mask_name,'pixelSHA256':digest,'labelSHA256':label_hash,'sourceManifest':str(manifest.resolve()),'sourceFrame':case['frame'],'kind':'procedural-or-derived' if procedural or key.startswith('derived-') else 'captured','courseFamily':session if procedural else session_course.get(session,'unassigned-negative-scene')})
summary={'version':1,'classes':{'0':'outside','1':'driving','2':'infield','255':'ignore'},'realCourseCount':len(real_courses),'warning':('Only one real course/viewpoint. Session validation is not unseen-course validation; procedural families are not captured courses.' if len(real_courses)<3 else 'Course IDs are user-assigned; validate independent courses and locations before release.')+' Test cases are excluded from training/selection.','minedNegativeGroups':a.mine_negative_group,'explicitValidationGroups':a.validation_group,'validationCourse':validation_course,'validationSession':validation_session,'sources':{str(p.resolve()):hashlib.sha256(p.read_bytes()).hexdigest() for p in a.manifests},'samples':rows}
(a.output/'dataset.json').write_text(json.dumps(summary,indent=2))
print(json.dumps({'samples':len(rows),'splits':{s:sum(r['split']==s for r in rows) for s in ['train','validation','test']},'realCourseCount':len(real_courses),'warning':summary['warning']},indent=2))
