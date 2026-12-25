#!/usr/bin/env python3
"""EVALUATION CONTROL ONLY: deliberately memorize one labeled layout.
Never a candidate detector. Predicts that layout even on negatives. This shows
why repeated fixed-view recordings cannot establish unseen-course capability.
"""
import argparse,json
from pathlib import Path
p=argparse.ArgumentParser();p.add_argument('manifest',type=Path);p.add_argument('known_reference',type=Path);p.add_argument('output',type=Path);a=p.parse_args()
course=json.loads(a.known_reference.read_text())['course']
a.output.write_text(json.dumps({c['id']:course for c in json.loads(a.manifest.read_text())['cases']},indent=2))
