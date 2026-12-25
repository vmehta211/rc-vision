#!/usr/bin/env python3
"""Label-aware evidence audit, evaluation only; never generates predictions."""
import argparse,json,math
from pathlib import Path
p=argparse.ArgumentParser();p.add_argument('manifest',type=Path);p.add_argument('evidence',type=Path);a=p.parse_args()
manifest=json.loads(a.manifest.read_text());evidence={r['id']:r for r in json.loads(a.evidence.read_text())['cases']};out=[]
for case in manifest['cases']:
 if not case.get('reference'):continue
 ref=json.loads((a.manifest.parent/case['reference']).read_text())['course'].get('startFinish')
 if not ref:continue
 row=evidence[case['id']];w,h=row['width'],row['height']
 def pt(p):return p['x']*w,p['y']*h
 def dist(p,q):return math.dist(pt(p),pt(q))
 def err(line):return min(max(dist(line['a'],ref['a']),dist(line['b'],ref['b'])),max(dist(line['a'],ref['b']),dist(line['b'],ref['a'])))
 ranked=sorted(row['segments'],key=err)
 best=ranked[0] if ranked else None
 out.append({'id':case['id'],'split':case['split'],'nearestEndpointErrorPixels':err(best) if best else None,'score':best['score'] if best else None})
print(json.dumps({'evidence':str(a.evidence),'cases':out,'nearReference':sum(r['nearestEndpointErrorPixels'] is not None and r['nearestEndpointErrorPixels']<=10 for r in out),'expected':len(out)},indent=2))
