# NanoTrack v2 → native Core ML

The app uses bundled pretrained **NanoTrack v2**, with native Swift crop/resize, box decoding and Core ML inference. There is no OpenCV, Python or third-party runtime in the app and no custom training. Motion confirms the initial moving target/reacquisition; the model follows that established appearance. It is not a semantic RC-car detector or multi-car identity system.

Source: [SiamTrackers/NanoTrack](https://github.com/HonglinChu/SiamTrackers/tree/248663fde6bf7c40190cf10ee396d5662919ecd3/NanoTrack), Apache-2.0. Exact source URLs, checkpoint hashes and conversion versions are in `RCVision/Models/provenance.json`; the license/notice are bundled. Only the two pinned `nanotrackv2` ONNX files are accepted by the exporter. Private recordings and the optional Python environment stay under ignored `edit/`.

On a Mac, in a separate conversion environment with coremltools 9.0, onnx 1.24.0 and OpenCV's Python DNN module:

```
python Tools/NanoTrack/export_coreml.py ONNX_DIRECTORY OUTPUT_DIRECTORY
python Tools/NanoTrack/verify_coreml.py ONNX_DIRECTORY OUTPUT_DIRECTORY REPORT.json
```

The explicit ONNX→MIL conversion supports only operators used by this pinned pair; unexpected graphs/hashes/attributes fail. It creates fixed-shape float32 ML Program packages for a 127×127 template backbone, 255×255 search backbone and two-input correlation head. Input/output is float32 NCHW, raw RGB 0–255. The frame buffer is downsampled from original color buffers to a maximum 640-pixel edge. Crops use integer centers, mean-color padding and half-pixel bilinear resize. No JPEG is decoded for live tracking. A single immutable template tensor is retained until acquisition/reseed/reset.

Swift postprocessing uses a stable two-class softmax, 16×16 stride-16 grids, scale/aspect penalties, the square-root 2-D Hann window and bounded size updates. Scale penalties use **target size**, not image position, and the search-size ratio is float 255/127, not integer division. Raw foreground confidence and weighted selection score are distinct and neither is a calibrated identity guarantee. Reject invalid tensors, blank/textureless evidence, implausible jumps and independently anchored scale drift. Motion correction/reacquisition breaks lap continuity. No predicted box is published through missing observations.

Core ML permits all available compute units. This is a scheduling preference, not proof of GPU/ANE usage. Model preparation and a bounded zero-tensor warm-up run on the tracking queue before acquisition; pending camera work remains bounded. The iPhone and `TrackingReplay --backend nanoTrack` share RaceEngine, model, guards and capture-PTS crossing logic. The legacy Vision backend remains injectable as a baseline (`--backend vision`); it is not a silent fallback if the model is missing.

Use the saved-video tools:

```
swift run -c release TrackingReplay --nano-single VIDEO.mov LOG.jsonl SINGLE.json
swift run -c release TrackingReplay VIDEO.mov CONFIG.json RACE.json --backend nanoTrack --until END_SECONDS
swift run -c release TrackingReplay VIDEO.mov CONFIG.json GAP.json --backend nanoTrack --until END_SECONDS --occlude 71.1:72.0
```

`--nano-single` uses the same first measured seed as the isolated OpenCV comparison, not automatic motion acquisition. Full race replay is the end-to-end check. `--until` aligns with the last actual race observation, excluding recorded setup tails after Stop. Review sampled identity/geometry against the video; boxes returned are not a full labeled accuracy score. Tensor parity, algorithm agreement, recorded race behavior and sustained physical iPhone performance are separate measurements.
