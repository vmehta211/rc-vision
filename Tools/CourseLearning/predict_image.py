#!/usr/bin/env python3
"""Try a local still image, then open a private editable proposal/label page."""
import argparse,base64,hashlib,json,subprocess,sys
from pathlib import Path
import cv2
p=argparse.ArgumentParser();p.add_argument('image',type=Path);p.add_argument('checkpoint',type=Path);p.add_argument('output',type=Path);a=p.parse_args();a.output.mkdir(parents=True,exist_ok=True)
image=cv2.imread(str(a.image),cv2.IMREAD_COLOR)
if image is None:raise ValueError('Image cannot be decoded')
h,w=image.shape[:2];scale=min(1,640/max(w,h));image=cv2.resize(image,(max(16,round(w*scale)),max(16,round(h*scale))),interpolation=cv2.INTER_AREA);h,w=image.shape[:2];bgra=cv2.cvtColor(image,cv2.COLOR_BGR2BGRA);pixels=bgra.tobytes();(a.output/'image.rcframe').write_bytes(f'RCFRAME1 {w} {h} 0.0\n'.encode()+pixels)
manifest={'version':1,'cases':[{'id':'image','session':'unreviewed-new-photo','split':'development','frame':'image.rcframe'}]};(a.output/'manifest.json').write_text(json.dumps(manifest,indent=2))
subprocess.run([sys.executable,str(Path(__file__).with_name('infer.py')),str(a.output/'manifest.json'),str(a.checkpoint),str(a.output/'prediction')],check=True)
course=json.loads((a.output/'prediction/predictions.json').read_text()).get('image');_,jpeg=cv2.imencode('.jpg',image,[cv2.IMWRITE_JPEG_QUALITY,90]);payload={'course':course,'ignored':[],'w':w,'h':h,'pixelSHA256':hashlib.sha256(pixels).hexdigest(),'image':'data:image/jpeg;base64,'+base64.b64encode(jpeg).decode()}
template=Path(__file__).with_name('annotator.html').read_text();(a.output/'review.html').write_text(template.replace('__DATA__',json.dumps(payload).replace('</','<\\/')))
print('Review/edit locally:',a.output/'review.html')
