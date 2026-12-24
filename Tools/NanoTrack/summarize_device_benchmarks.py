#!/usr/bin/env python3
"""Summarize private on-device ReplayBenchmark JSON trials without third-party packages."""
import argparse,json,statistics
from pathlib import Path
p=argparse.ArgumentParser(description=__doc__);p.add_argument('directory',type=Path);p.add_argument('output',type=Path);a=p.parse_args()
reports=[json.loads(f.read_text())['result'] for f in sorted(a.directory.glob('trial-*.json'))]
if not reports or any(r.get('status')!='completed' for r in reports):p.error('Completed trial reports are required')
if len({(r['input']['videoSHA256'],r['input']['logSHA256'],r['input']['endVideoPTS']) for r in reports})!=1:p.error('Input hashes/race intervals differ')
names={0:'Nominal',1:'Fair',2:'Serious',3:'Critical'};summary={}
for backend in ['nanoTrack','vision']:
    rows=[r for r in reports if r['backend']==backend]
    if not rows:continue
    paced=[r['paced']['summary'] for r in rows];capacity=[r['capacity']['summary'] for r in rows]
    duration=sum(s['elapsedSeconds'] for s in paced)
    summary[backend]={'trials':len(rows),'pacedWallSeconds':duration,'pacedFrames':sum(s['frames'] for s in paced),
       'pacedFPS':sum(s['frames'] for s in paced)/duration,
       'cpuPercent':sum(s['cpuPercent']*s['elapsedSeconds'] for s in paced)/duration,
       'peakResidentMiB':max(s['peakResidentMB'] for s in paced),'peakFootprintMiB':max(s['peakFootprintMB'] for s in paced),
       'capacityFPS':sum(s['frames'] for s in capacity)/sum(s['elapsedSeconds'] for s in capacity),
       'meanFrameMS':statistics.mean(s['meanFrameMS'] for s in paced),
       'capacityThermalStarts':[r['capacity']['thermalStart'] for r in rows],
       'nominalCapacityFPS':(sum(r['capacity']['summary']['frames'] for r in rows if r['capacity']['thermalStart']==0)/sum(r['capacity']['summary']['elapsedSeconds'] for r in rows if r['capacity']['thermalStart']==0)) if any(r['capacity']['thermalStart']==0 for r in rows) else None,
       'meanFootprintMiB':statistics.mean(t['footprintMB'] for r in rows for t in r['paced']['samples'] if 'footprintMB' in t),
       'thermalStarts':[names[r['paced']['thermalStart']] for r in rows],
       'thermalMax':names[max(r['paced']['thermalMax'] for r in rows)],
       'lapsPerPass':[q['completedLaps'] for r in rows for q in r['paced']['passes']],
       'lossesPerPass':[q['lossTransitions'] for r in rows for q in r['paced']['passes']],
       'trackedFramesPerPass':[q['trackedFrames'] for r in rows for q in r['paced']['passes']]}
lines=['# iPhone saved-video comparison','',
 'Same saved video/course and race interval; separate fresh app processes in counterbalanced order. Camera, JPEG stream, recording and race audio disabled; app dimmed. CPU 100% means one core; memory is sampled process MiB. These are replay results, not full live-camera frame rates.','',
 '| Tracker | Trials | Paced CPU | Mean footprint | Peak footprint | Nominal-start uncapped FPS | Paced FPS | Max paced thermal |',
 '| --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |']
for backend,s in summary.items():
 lines.append(f'| {backend} | {s["trials"]} | {s["cpuPercent"]:.1f}% | {s["meanFootprintMiB"]:.1f} MiB | {s["peakFootprintMiB"]:.1f} MiB | {(s["nominalCapacityFPS"] if s["nominalCapacityFPS"] is not None else s["capacityFPS"]):.1f} | {s["pacedFPS"]:.2f} | {s["thermalMax"]} |')
lines+=['','The first NanoTrack capacity test started at Fair; compare the separately recorded Nominal-start capacity results when matching thermal categories. All paced results include their actual starting categories.\n\nBattery drain is not measured: the user chose to keep the phone charging. Thermal categories are not Celsius; equal categories do not establish equal temperatures. GPU/ANE utilization and total system energy are not inferred from CPU time.','', '## Quality and thermal checks','']
for backend,s in summary.items():lines.append(f'- {backend}: paced pass lap counts {s["lapsPerPass"]}, loss transitions {s["lossesPerPass"]}, tracked frames {s["trackedFramesPerPass"]}; thermal starts {s["thermalStarts"]}.')
lines+=['','## Per-trial measurements','']
for i,r in enumerate(reports,1):
 q=r['paced'];s=q['summary'];lines.append(f'- Trial {i} {r["backend"]}: CPU {s["cpuPercent"]:.2f}%, peak resident {s["peakResidentMB"]:.2f} MiB / footprint {s["peakFootprintMB"]:.2f} MiB, capacity {r["capacity"]["summary"]["fps"]:.2f} FPS, paced {s["fps"]:.3f} FPS; thermal {names[q["thermalStart"]]} → {names[q["thermalMax"]]} → {names[q["thermalEnd"]]}.')
a.output.parent.mkdir(parents=True,exist_ok=True);a.output.write_text('\n'.join(lines)+'\n');a.output.with_suffix('.json').write_text(json.dumps(summary,indent=2));print(json.dumps(summary,indent=2))
