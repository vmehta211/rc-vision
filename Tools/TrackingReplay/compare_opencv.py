#!/usr/bin/env python3
"""Optional local tracker comparison. Requires opencv-contrib-python in a separate environment.
No app dependency, uploads, lap interpolation or automatic reseeding. A returned box is not accuracy.
"""
import argparse, hashlib, json, time
from pathlib import Path
import cv2

p = argparse.ArgumentParser(description=__doc__)
p.add_argument('video', type=Path); p.add_argument('log', type=Path); p.add_argument('output', type=Path)
p.add_argument('--tracker', choices=['csrt', 'kcf', 'nano'], required=True)
p.add_argument('--models', type=Path, help='NanoTrack v2 directory: nanotrack_backbone_sim.onnx and nanotrack_head_sim.onnx')
a = p.parse_args()
if a.log.stat().st_size > 128*1024*1024: p.error('Log exceeds 128 MiB')
rows = [json.loads(line) for line in a.log.open()]
zero = next(r['videoTimeZeroCapturePTS'] for r in rows if r['type'] == 'sessionStarted')
seed = next(r for r in rows if r['type'] == 'raceFrame' and r['fields'].get('car', {}).get('acquired') and r['fields']['car'].get('box'))
box = seed['fields']['car']['box']; start_pts = seed['capturePTS'] - zero
models = []
def sha(path):
    h = hashlib.sha256()
    with path.open('rb') as f:
        for block in iter(lambda: f.read(1024*1024), b''): h.update(block)
    return h.hexdigest()
if a.tracker == 'nano':
    if not a.models: p.error('--models is required for NanoTrack v2')
    params = cv2.TrackerNano_Params()
    params.backbone = str(a.models/'nanotrack_backbone_sim.onnx')
    params.neckhead = str(a.models/'nanotrack_head_sim.onnx')
    models = [{'name': Path(path).name, 'sha256': sha(Path(path))} for path in [params.backbone, params.neckhead]]
    tracker = cv2.TrackerNano_create(params)
else:
    tracker = {'csrt': cv2.TrackerCSRT_create, 'kcf': cv2.TrackerKCF_create}[a.tracker]()
cap = cv2.VideoCapture(str(a.video)); started = False; results = []; begin = time.monotonic()
while len(results) < 200_000:
    ok, image = cap.read()
    if not ok: break
    pts = cap.get(cv2.CAP_PROP_POS_MSEC)/1000
    if pts < start_pts - .02: continue
    height = max(16, round(image.shape[0]*640/image.shape[1])); image = cv2.resize(image, (640, height))
    if not started:
        rect = tuple(round(box[k]*dim) for k, dim in [('x',640),('y',height),('width',640),('height',height)])
        tracker.init(image, rect); started = True
    ok, rect = tracker.update(image)
    results.append({'videoPTS': pts, 'capturePTS': zero+pts, 'box': dict(zip(['x','y','width','height'], [v/d for v,d in zip(rect, [640,height,640,height])])) if ok else None})
cap.release()
report = {'tracker': a.tracker, 'opencv': cv2.__version__, 'models': models, 'videoSHA256': sha(a.video), 'logSHA256': sha(a.log),
          'seedCapturePTS': seed['capturePTS'], 'seed': box, 'processingSeconds': time.monotonic()-begin,
          'scope': 'Single initialization; no app motion recovery, geometry, lap timing or labeled accuracy score. Mac inference is not iPhone performance.', 'frames': results}
a.output.parent.mkdir(parents=True, exist_ok=True); a.output.write_text(json.dumps(report))
print(f'{a.tracker}: {len(results)} frames in {report["processingSeconds"]:.2f}s; boxes returned {sum(r["box"] is not None for r in results)}. Inspect identity against video.')
