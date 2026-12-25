# M-LSD calibration experiment and Core ML export

Official Apache-2.0 NAVER M-LSD, pinned at commit
`453cafa09467d0272760578d35c1fda38e8895a5`.
No training. Python/TensorFlow/OpenCV are development tools only; the iOS app
uses native Core ML and bounded Swift postprocessing with no runtime packages.
Private frames, labels, upstream checkout and reports stay in ignored `edit/`.

```
uv venv --python 3.11 edit/mlsd-env
uv pip install --python edit/mlsd-env/bin/python -r Tools/MLSD/requirements.txt
git clone https://github.com/navervision/mlsd.git edit/mlsd-upstream
git -C edit/mlsd-upstream checkout 453cafa09467d0272760578d35c1fda38e8895a5
edit/mlsd-env/bin/python Tools/MLSD/infer.py MANIFEST MODEL.tflite EVIDENCE.json
edit/mlsd-env/bin/python Tools/MLSD/select_gates.py EVIDENCE.json BASELINE/results.json PREDICTIONS.json
.build/release/TrackBenchmark --run MANIFEST OUT --mode adaptive --predictions PREDICTIONS.json
```

`infer.py` reads original packed BGRA benchmark frames, never labels. It follows
the upstream RGB Gradio preprocessing (area resize) and retains bounded top-200
line evidence. `select_gates.py` receives only automatic contour proposals and
model evidence; it never reads reference geometry. `evaluate_evidence.py` reads
labels solely to audit whether raw measured segments cover the reference strip;
its output is never used for prediction. Evidence recall is not automatic gate
accuracy. Report imported score timing separately from model/contour time.

```
edit/mlsd-env/bin/python Tools/MLSD/export_coreml.py edit/mlsd-upstream/tflite_models/M-LSD_512_large_fp32.tflite edit/mlsd-test/MLSD.mlpackage
swift build -c release --product TrackBenchmark
.build/release/TrackBenchmark --run MANIFEST BASELINE --mode adaptive --without-mlsd
.build/release/TrackBenchmark --run MANIFEST NATIVE --mode adaptive
python3 Tools/TrackBenchmark/compare.py BASELINE/results.json NATIVE/results.json
```

Export reconstructs only the pinned binary's dense network, with exact weights,
stride/padding/activation/resize options. Original center channel 7 and original
displacements 8–11 are used, matching the TFLite export. Unknown operators fail.
FP32 tensor parity checks gray, patterned and seeded-noise inputs on Core ML CPU:
score tolerance 0.002; displacement tolerance 0.1 map pixel (at most 0.25 source
pixel at 640px). The parity JSON records measured errors rather than claiming
bitwise equivalence. Bundled hashes and license are in `RCVision/Models`.

The native app uses half-pixel bilinear RGB float resizing, 3x3 score NMS,
200 strongest centers, score >=0.1, and minimum 5-map-pixel segments. This resize
differs from the upstream area-resized experiment, so the native saved-frame
benchmark is required before deployment. No color threshold selects model lines.
Model inference runs only after a successful one-shot automatic boundary proposal
with no existing finish gate. Both endpoints must form a nearby finite bridge;
parallel corners, unsupported extension, non-lane spans and competing bridges
abstain. Existing color-supported gates and active saved geometry are preserved.
Load/inference failures are diagnostic, and leave the editable manual fallback.
