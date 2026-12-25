# Local track calibration benchmark

No training, cloud calls, third-party packages, user course coordinates or private footage are bundled. The executable calls the shipping `TrackLayoutDetector`; reference geometry is accessible only to the scorer after inference. Run in Release for meaningful timing.

```
swift build -c release --product TrackBenchmark
.build/release/TrackBenchmark --make-fixtures edit/example-benchmark
.build/release/TrackBenchmark --run edit/example-benchmark/manifest.json edit/example-baseline --mode legacy --split development
.build/release/TrackBenchmark --run edit/example-benchmark/manifest.json edit/example-candidate --mode adaptive --split development
python3 Tools/TrackBenchmark/compare.py edit/example-baseline/results.json edit/example-candidate/results.json
```

Freeze a candidate before running `--split heldout`. The procedural cases exercise unseen border colors, perspective, missing borders, uniform scenes and open room edges. They are test fixtures, not real-world accuracy or training data.

For a private real-video corpus, extract native recording frames without MJPEG or image-decoder color round trips:

```
.build/release/TrackBenchmark --extract INPUT.mov 8 edit/frame.rcframe
```

`--crop INPUT.rcframe X Y WIDTH HEIGHT OUTPUT.rcframe` creates a same-session cropped-source challenge, using top-left pixel coordinates. Crops are derived data, not independent captured scenes; keep them in their parent recording split.

This writes a bounded 640-pixel packed BGRA frame with recording-relative video PTS plus a PNG for annotation/review. Capture PTS must come from the recording log/video-zero mapping if needed; the tool does not invent it. Camera pose/format/rotation must match the reference label, otherwise annotate separately. Uncertain occluded areas are ignored explicitly, not silently treated as verified geometry.

Manifest version 1 contains `cases` with `id`, `session`, `split`, relative `frame`, optional relative `reference` and optional `ignored` polygons. IDs are filename-safe. A reference file contains `course` with normalized top-left `outer`, `infield` and `startFinish`. No reference means a negative/no-track case. Validation rejects mixed splits within a recording session and exact duplicate pixel data across splits. At most 256 cases, bounded raw frames and 2 MB manifests are allowed. Use private data under ignored `edit/`.

Reports include per-case video PTS, source-pixel/reference hashes, executable/manifest hashes, scan milliseconds, proposal/error and bounded diagnostic strings. Missing detections score zero overlap; negatives are reported separately. Metrics: visible drivable-area intersection-over-union, symmetric boundary error in image pixels, false exclusion of known driving surface as infield, endpoint-order-invariant finite gate error and angle. Mean overlap always includes abstentions. `compare.py` rejects mismatched inputs/labels, reports regressions and checks aggregate gains without more false courses, reduced detection coverage fewer correct gates or more incorrect proposed gates. The gate summary uses 10-pixel/15-degree evaluation tolerances, not timing-accuracy claims.

`index.html` is a local comparison gallery: pink reference, green prediction. `--case ID --debug` additionally exports intermediate masks for one case. Normal iteration reads compact comparisons rather than dumping logs or re-installing the app after every edit.

For later pretrained-model experiments, `--predictions PROPOSALS.json` accepts an ID-to-`CourseConfiguration` map. Missing IDs count as abstentions. Identical references/frames and the same scorer apply; geometry labels must never be supplied to the model as if they were automatic predictions.

The default adaptive detector now includes the bundled one-shot M-LSD bridge
proposal. Use `--without-mlsd` for the contour/color baseline. `compare.py` also
recognizes increased correct-gate coverage as an improvement when IoU is preserved
and no additional false courses or incorrect gates appear. Setup scan timings
include model work for native runs; imported predictions do not measure inference.
See `Tools/MLSD/RESULTS.md` for measured limits of this candidate.
