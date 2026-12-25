#!/usr/bin/env python3
"""Compare two identical-input benchmark reports; requires only Python's standard library."""
import argparse, json, statistics
p=argparse.ArgumentParser();p.add_argument('baseline');p.add_argument('candidate');p.add_argument('--json');a=p.parse_args()
base=json.load(open(a.baseline));candidate=json.load(open(a.candidate))
if base.get('manifestSHA256')!=candidate.get('manifestSHA256') or not base.get('manifestSHA256'):
    raise SystemExit('Reports must have identical, fingerprinted manifests')
b={r['id']:r for r in base['cases']};c={r['id']:r for r in candidate['cases']}
if b.keys()!=c.keys():raise SystemExit('Case sets differ')
for k in b:
    if any(b[k].get(v)!=c[k].get(v) for v in ['frameSHA256','referenceSHA256','split','session']):
        raise SystemExit('Input/label mismatch: '+k)
def summary(rows):
    positives=[r['score'] for r in rows if 'drivableIoU' in r['score']]
    negatives=[r['score'] for r in rows if 'drivableIoU' not in r['score']]
    return {'positiveCases':len(positives),'detected':sum(s['detected'] for s in positives),
            'meanIoU':statistics.mean(s['drivableIoU'] for s in positives) if positives else None,
            'meanBoundaryPixels':statistics.mean(s['boundaryMeanPixels'] for s in positives if 'boundaryMeanPixels' in s) if positives else None,
            'meanFalseInfieldExclusion':statistics.mean(s['falseInfieldExclusion'] for s in positives) if positives else None,
            'negativeCases':len(negatives),'falsePositives':sum(s['falsePositive'] for s in negatives),
            'gateExpected':sum(s['gateExpected'] for s in positives),
            'incorrectGates':sum(s['gateDetected'] and (not s['gateExpected'] or s.get('gateEndpointPixels',float('inf'))>10 or s.get('gateAngleDegrees',float('inf'))>15) for s in positives+negatives),
            'correctGates':sum(s.get('gateEndpointPixels',float('inf'))<=10 and s.get('gateAngleDegrees',float('inf'))<=15 for s in positives),
            'meanScanMS':statistics.mean(r['processingMS'] for r in rows)}
old=summary(b.values());new=summary(c.values())
regressions=sorted([{'id':k,'iouDelta':c[k]['score']['drivableIoU']-b[k]['score']['drivableIoU']} for k in b if 'drivableIoU' in b[k]['score']],key=lambda r:r['iouDelta'])
result={'baseline':old,'candidate':new,'worstIoUDeltas':regressions[:3],
        'batchImproves':new['falsePositives']<=old['falsePositives'] and new['detected']>=old['detected'] and new['correctGates']>=old['correctGates'] and new['incorrectGates']<=old['incorrectGates'] and (new['meanIoU'] or 0)>=(old['meanIoU'] or 0)-0.001 and ((new['meanIoU'] or 0)>(old['meanIoU'] or 0)+0.01 or new['correctGates']>old['correctGates'])}
print(json.dumps(result,indent=2))
if a.json:
    with open(a.json,'w') as f:json.dump(result,f,indent=2)
