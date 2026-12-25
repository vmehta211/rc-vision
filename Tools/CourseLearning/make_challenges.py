#!/usr/bin/env python3
"""Deterministic procedural + transformed-capture stress corpus, never real-world claims.
All derivatives remain in their parent session/split. Complete unseen layout
families are reserved for validation. Generated labels are written for the scorer,
not read by inference. Outputs are private by default under ignored edit/.
"""
import argparse,hashlib,json,math
from pathlib import Path
import cv2,numpy as np
from geometry import valid_polygon,polygon_mask
p=argparse.ArgumentParser();p.add_argument('output',type=Path);p.add_argument('--real-manifest',type=Path);p.add_argument('--seed',type=int,default=2501);p.add_argument('--suite',choices=['discovery','lockbox','confirmation'],default='discovery');a=p.parse_args();out=a.output;out.mkdir(parents=True,exist_ok=True)
W,H=640,360
layouts={
 'chicane':([(.08,.14),(.45,.08),(.52,.18),(.86,.15),(.92,.4),(.83,.87),(.52,.91),(.43,.81),(.14,.88),(.08,.58)],[(.28,.35),(.47,.32),(.52,.42),(.69,.36),(.73,.58),(.6,.7),(.49,.64),(.29,.72),(.24,.56)]),
 'hairpin':([(.09,.12),(.88,.12),(.93,.3),(.88,.88),(.12,.88),(.07,.65)],[(.26,.29),(.7,.29),(.73,.4),(.4,.43),(.38,.55),(.72,.60),(.7,.73),(.25,.72),(.23,.6),(.3,.52),(.23,.42)]),
 'offset-island':([(.12,.1),(.8,.1),(.92,.32),(.86,.88),(.35,.92),(.07,.73)],[(.23,.32),(.53,.27),(.71,.41),(.67,.69),(.33,.75),(.2,.56)]),
 'switchback':([(.08,.12),(.85,.1),(.94,.32),(.88,.89),(.62,.92),(.52,.79),(.32,.91),(.1,.79)],[(.25,.3),(.63,.28),(.73,.4),(.55,.48),(.73,.61),(.62,.73),(.49,.63),(.35,.73),(.24,.56)]),
 'validation-double-kink':([(.1,.15),(.4,.08),(.49,.18),(.82,.13),(.91,.36),(.82,.54),(.91,.79),(.62,.9),(.48,.79),(.19,.9),(.08,.66),(.18,.43)],[(.3,.34),(.46,.32),(.52,.4),(.67,.33),(.73,.48),(.62,.56),(.71,.68),(.53,.71),(.43,.61),(.28,.7),(.26,.53)]),
 'validation-pentagon':([(.5,.07),(.93,.37),(.78,.9),(.22,.9),(.07,.37)],[(.45,.31),(.69,.42),(.63,.69),(.35,.74),(.26,.46)])}
quads=[[(.03,.08),(.96,.1),(.97,.93),(.04,.94)],[(.26,.08),(.83,.16),(.99,.93),(.03,.84)],[(.09,.26),(.84,.03),(.96,.82),(.23,.98)],[(.35,.12),(.91,.28),(.84,.95),(.02,.64)]]
if a.suite in ['lockbox','confirmation']:
 layouts={
  'validation-kidney':([(.11,.18),(.37,.08),(.62,.16),(.87,.11),(.94,.38),(.82,.61),(.89,.84),(.62,.93),(.4,.78),(.15,.88),(.06,.59)],[(.29,.35),(.44,.28),(.6,.36),(.72,.3),(.73,.48),(.59,.58),(.7,.71),(.5,.7),(.4,.58),(.26,.65),(.21,.5)]),
  'validation-hook':([(.08,.15),(.8,.1),(.94,.31),(.9,.84),(.65,.92),(.5,.8),(.25,.91),(.08,.73)],[(.26,.32),(.67,.28),(.75,.42),(.72,.68),(.56,.72),(.55,.5),(.37,.48),(.35,.68),(.24,.7)]),
  'validation-diamond-infield':([(.13,.21),(.63,.08),(.9,.25),(.91,.64),(.7,.91),(.27,.91),(.07,.6)],[(.49,.27),(.73,.47),(.55,.74),(.25,.62),(.29,.42)])}
 quads=[[(.12,.04),(.94,.2),(.89,.94),(.04,.81)],[(.32,.12),(.94,.22),(.85,.96),(.02,.75)],[(.04,.28),(.82,.05),(.98,.8),(.22,.97)],[(.18,.1),(.91,.09),(.99,.89),(.04,.97)]]
colors=[(40,105,215),(210,55,55),(220,220,210),(40,40,45),(230,190,40),(75,170,105),(190,65,175),(225,135,45)]
def poly(points):return {'points':[{'x':float(x),'y':float(y)} for x,y in points]}
def project(points,matrix):return cv2.perspectiveTransform(np.array(points,np.float32)[None],matrix)[0]
def drawline(image,line,color,thickness):cv2.line(image,tuple(np.round(line[0]*[W,H]).astype(int)),tuple(np.round(line[1]*[W,H]).astype(int)),color,thickness,cv2.LINE_AA)
def intersections(points,y):
 values=[]
 for (x1,y1),(x2,y2) in zip(points,np.roll(points,-1,axis=0)):
  if (y1>y)!=(y2>y):values.append(x1+(y-y1)*(x2-x1)/(y2-y1))
 return sorted(values)
def gate(outer,inner):
 for y in [.5,.45,.55,.4,.6]:
  aa,bb=intersections(outer,y),intersections(inner,y)
  if aa and bb and bb[0]-aa[0]>.04:return np.array([[aa[0],y],[bb[0],y]],np.float32)
 raise ValueError('No visible gate')
def pixels(points):return np.round(points*[W,H]).astype(np.int32)
def scene(rng):
 yy,xx=np.mgrid[:H,:W];noise=rng.normal(0,2,(H,W));texture=8*np.sin(xx*.023)*np.sin(yy*.019)+noise
 base=np.stack([180+texture,170+texture,145+texture],axis=-1)
 if a.suite=='confirmation':base+=rng.uniform(-25,25,(1,1,3))
 base[:55]=[120,113,105]
 image=np.clip(base,0,255).astype(np.uint8)
 for y in [100,170,260,350]:cv2.line(image,(0,y),(W,y-8),(142,137,120),1)
 for x in range(40,W,110):cv2.line(image,(x,50),(int((x-W/2)*1.8+W/2),H),(145,139,123),1)
 # Furniture, a sofa, patterned boxes and cables; no course coordinates enter these.
 cv2.rectangle(image,(15,5),(175,62),(80,95,85),-1);cv2.rectangle(image,(22,17),(168,54),(130,145,120),3)
 cv2.rectangle(image,(440,0),(580,60),(210,205,190),-1)
 for x in range(450,580,22):cv2.rectangle(image,(x,8),(x+14,50),(45,48,50),2)
 for _ in range(12):
  x=int(rng.choice([rng.integers(0,45),rng.integers(590,640)]));y=int(rng.integers(60,H));size=int(rng.integers(8,25));color=tuple(map(int,rng.integers(40,210,3)))
  cv2.rectangle(image,(x-size,y-size),(x+size,y+size),color,-1)
 return image
cases=[];details=[]
def write_case(key,session,split,image,course,ignored,meta):
 path=out/(key+'.rcframe');rgba=cv2.cvtColor(image,cv2.COLOR_RGB2BGRA);raw=rgba.tobytes();path.write_bytes(f'RCFRAME1 {W} {H} 0.0\n'.encode()+raw)
 cv2.imwrite(str(out/(key+'.png')),cv2.cvtColor(image,cv2.COLOR_RGB2BGR))
 entry={'id':key,'session':session,'split':split,'frame':path.name,'ignored':ignored}
 if course:
  assert all(valid_polygon(course[k]) for k in ['outer','infield'])
  ref=key+'-reference.json';(out/ref).write_text(json.dumps({'course':course},indent=2));entry['reference']=ref
 cases.append(entry);details.append(dict(id=key,frameSHA256=hashlib.sha256(raw).hexdigest(),**meta))
for layout_index,(name,(outer0,inner0)) in enumerate(layouts.items()):
 split='heldout' if name.startswith('validation-') else 'development'
 for variant in range(8):
  rng=np.random.default_rng(a.seed+layout_index*100+variant);matrix=cv2.getPerspectiveTransform(np.array([(0,0),(1,0),(1,1),(0,1)],np.float32),np.array(quads[variant%4],np.float32));outer=project(outer0,matrix);inner=project(inner0,matrix);strip=project(gate(np.array(outer0),np.array(inner0)),matrix)
  image=scene(rng);color=colors[(variant+layout_index)%len(colors)];thickness=3+variant%3
  for pts in [outer,inner]:cv2.polylines(image,[pixels(pts)],True,color,thickness,cv2.LINE_AA)
  has_gate=variant!=7
  if has_gate:drawline(image,strip,color,thickness)
  # Small cone bases add border evidence; their ground contact remains visible.
  for pts in [outer,inner]:
   for x,y in pixels(pts)[::2]:cv2.fillConvexPoly(image,np.array([[x-3,y],[x+3,y],[x,y-8]]),(225,120,100))
  ignored=[]
  if variant in [3,5]:
   # A parked car occludes one segment; uncertain regions are explicit in scoring.
   center=pixels(outer)[2];x,y=map(int,center);x=min(W-25,max(25,x));y=min(H-20,max(20,y))
   cv2.rectangle(image,(x-18,y-10),(x+18,y+10),(50,65,85),-1)
   for dx in [-14,14]:
    for dy in [-11,11]:cv2.circle(image,(x+dx,y+dy),4,(20,20,20),-1)
   ignored.append(poly([(max(0,x-25)/W,max(0,y-19)/H),(min(W-1,x+25)/W,max(0,y-19)/H),(min(W-1,x+25)/W,min(H-1,y+19)/H),(max(0,x-25)/W,min(H-1,y+19)/H)]))
  exposure=[1.,.55,1.25,.8,1.,.7,1.1,.9][variant];balance=np.array([(1,1,1),(1.2,1.,.75),(.8,1.,1.2),(1.,1.,1.)][variant%4]);image=image.astype(np.float32)*exposure*balance
  yy,xx=np.mgrid[:H,:W]
  if variant in [3,4,6]:image*=np.where(xx+yy*.7>350,.56,1.)[:,:,None]
  if variant==6:image+=80*np.exp(-((xx-400)**2/7000+(yy-235)**2/1500))[:,:,None]
  image=np.clip(image,0,255).astype(np.uint8)
  if variant==5:image=cv2.GaussianBlur(image,(5,5),1.1)
  course={'outer':poly(outer),'infield':poly(inner)}
  if has_gate:course['startFinish']={'a':dict(zip(['x','y'],map(float,strip[0]))),'b':dict(zip(['x','y'],map(float,strip[1])))}
  write_case(f'procedural-{name}-{variant}',f'procedural-layout-{name}',split,image,course,ignored,{'kind':'procedural','layout':name,'angle':variant%4,'lighting':variant,'tapeRGB':color,'gateVisible':has_gate,'seed':a.seed+layout_index*100+variant})
# Negative/ambiguous room cases; plausible multiple loops deliberately require abstention.
for kind in ['bare-floor','rug','open-cable','wall-edges','two-courses','clutter']:
 for variant in range(3):
  rng=np.random.default_rng(a.seed+2000+variant);image=scene(rng)
  if kind=='rug':
   cv2.rectangle(image,(90,100),(540,310),(110,65,75),-1)
   for inset in [0,9,25]:cv2.rectangle(image,(90+inset,100+inset),(540-inset,310-inset),(180,130,85),3)
   if a.suite=='confirmation':
    # New rug widths/colors/texture and fringes, not the mined uniform rectangle.
    left=int(rng.integers(70,140));right=int(rng.integers(490,580));top=int(rng.integers(90,140));bottom=int(rng.integers(285,335));fill=tuple(map(int,rng.integers(55,165,3)))
    image=scene(rng);cv2.rectangle(image,(left,top),(right,bottom),fill,-1)
    for xx in range(left,right,13):
     cv2.line(image,(xx,top),(xx+20,bottom),tuple(min(255,c+25) for c in fill),1)
     cv2.line(image,(xx,top-6),(xx,top),(190,175,160),1)
    for inset in [0,10,24]:cv2.rectangle(image,(left+inset,top+inset),(right-inset,bottom-inset),(190,145,95),3)
  elif kind=='open-cable':cv2.polylines(image,[np.array([[30,250],[130,290],[380,270],[500,160],[600,200]])],False,colors[variant],4)
  elif kind=='wall-edges':
   for i in range(4):cv2.rectangle(image,(30+i*120,10),(110+i*120,95),colors[variant],3)
  elif kind=='two-courses':
   for cx in [165,475]:
    cv2.ellipse(image,(cx,210),(135,95),0,0,360,colors[variant],4);cv2.ellipse(image,(cx,210),(75,45),0,0,360,colors[variant],4)
  elif kind=='clutter':
   for _ in range(35):
    x,y=map(int,rng.integers([20,70],[620,340]));cv2.rectangle(image,(x-10,y-7),(x+10,y+7),tuple(map(int,rng.integers(30,220,3))),-1)
  image=np.clip(image.astype(float)*[.65,1.,1.2][variant],0,255).astype(np.uint8)
  write_case(f'negative-{kind}-{variant}',f'negative-family-{kind}','heldout' if a.suite!='discovery' or kind in ['two-courses','rug'] else 'development',image,None,[],{'kind':'procedural-negative','family':kind,'ambiguous':kind in ['two-courses','rug'],'lighting':variant})
if a.real_manifest and a.suite=='discovery':
 original=json.loads(a.real_manifest.read_text());selected=[];seen=set()
 for case in original['cases']:
  if case.get('reference') and case['session'] not in seen:seen.add(case['session']);selected.append(case)
 for case in selected:
  blob=(a.real_manifest.parent/case['frame']).read_bytes();header,data=blob.split(b'\n',1);_,w,h,_=header.decode().split();w,h=int(w),int(h);assert (w,h)==(W,H)
  image=np.frombuffer(data,np.uint8).reshape(H,W,4)[:,:,[2,1,0]];reference=json.loads((a.real_manifest.parent/case['reference']).read_text())['course']
  for variant in range(4):
   if variant==0:matrix=np.array([[.91,-.055,.07],[.035,.88,.02],[0,0,1]],np.float32)
   elif variant==1:matrix=np.array([[.86,.06,.02],[-.02,.87,.10],[.025,-.025,1]],np.float32)
   else:matrix=np.eye(3,dtype=np.float32)
   px=np.diag([W,H,1])@matrix@np.diag([1/W,1/H,1]);transformed=cv2.warpPerspective(image,px,(W,H),borderMode=cv2.BORDER_REFLECT_101)
   if variant==2:transformed=np.clip(transformed.astype(float)*np.array([1.0,.8,.63])*.65,0,255).astype(np.uint8)
   if variant==3:
    hsv=cv2.cvtColor(transformed,cv2.COLOR_RGB2HSV);hsv[:,:,0]=((hsv[:,:,0].astype(int)+55)%180).astype(np.uint8);transformed=cv2.cvtColor(hsv,cv2.COLOR_HSV2RGB)
   course={k:poly(project([[p['x'],p['y']] for p in reference[k]['points']],matrix)) for k in ['outer','infield']}
   if reference.get('startFinish'):
    pts=project([[reference['startFinish'][k]['x'],reference['startFinish'][k]['y']] for k in ['a','b']],matrix);course['startFinish']={k:dict(zip(['x','y'],map(float,pt))) for k,pt in zip(['a','b'],pts)}
   ignored=[poly(project([[p['x'],p['y']] for p in region['points']],matrix)) for region in case.get('ignored',[])]
   write_case(f'derived-{case["id"]}-{variant}',case['session'],case['split'],transformed,course,ignored,{'kind':'transformed-capture','sourceCase':case['id'],'sourceSHA256':hashlib.sha256(data).hexdigest(),'transform':variant,'notIndependentCapture':True})
(out/'manifest.json').write_text(json.dumps({'version':1,'cases':cases},indent=2))
(out/'provenance.json').write_text(json.dumps({'generatorSHA256':hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),'seed':a.seed,'suite':a.suite,'cases':details,'warning':'Procedural/derived stress tests are not independent real-world evidence. Split by entire layout/negative family; derivatives retain parent recording split.'},indent=2))
print('Created',len(cases),'stress cases:',sum(bool(c.get('reference')) for c in cases),'positive,',sum(not c.get('reference') for c in cases),'negative/ambiguous')
