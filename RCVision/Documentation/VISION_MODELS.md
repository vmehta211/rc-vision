# Open-source segmentation candidates

This section began as a source/license/runtime review. Subsequent sections record the NanoTrack and M-LSD integrations and the separate Mac-only course-learning experiments. Segmentation candidates in this table are not enabled in the production app. TrackBenchmark can import normalized course proposals from another detector with `--predictions` and score them against the same private labels.

| Candidate | Verified upstream facts | Proposed role / remaining work |
| --- | --- | --- |
| [SAM 2](https://github.com/facebookresearch/sam2) | Promptable image/video segmentation. Upstream says checkpoints and training code use Apache 2.0. Python/PyTorch reference implementation. | Offline labeling/comparison teacher. Prompts and geometry selection still need evaluation; Intel Mac costs are unmeasured. |
| [MobileSAM](https://github.com/ChaoningZhang/MobileSAM) | Lightweight promptable SAM variant; repository lists Apache 2.0. | Candidate for a compact inference experiment. Validate exact checkpoint terms, preprocessing, export and iPhone costs before integration. |
| [EdgeSAM](https://github.com/chongzhou96/EdgeSAM) | Upstream supplies Core ML encoder/decoder packages and conversion scripts. [S-Lab License 1.0](https://github.com/chongzhou96/EdgeSAM/blob/master/LICENSE) permits non-commercial use; commercial use requires contacting contributors. | Technically convenient Core ML experiment, but license limits affect a future distributed product. No weights adopted. |

A segmentation mask is not automatically a logical RC course. Region prompting, outer/infield topology, gap uncertainty, marker/edge support and a uniquely supported transverse start/finish remain necessary. None of the upstream throughput claims establish performance on this iPhone or this app.

Evaluate pretrained inference before considering fine-tuning. Use independent course/session splits and score false accepted courses, missing gates and visible geometry, not only overlap on the one approved course. Online photos without trustworthy geometry labels are not an accuracy benchmark. Preserve source/checkpoint/license provenance for any later experiment.


## RC car tracking: recorded comparison

Compared OpenCV CSRT, KCF and pretrained **NanoTrack v2** against the latest original 93.835-second race recording. Each baseline used one initialization from the first actual moving-car acquisition, 640-pixel-wide frames, no manual reseeding and no app motion recovery. This is an isolated tracker comparison, not an end-to-end lap-scoring benchmark. OpenCV 5.1.0 ran locally on the Intel Mac; no user media or packages were committed.

- **CSRT:** returned boxes for all 1,315 processed frames but transferred to the parked blue car by the 16-second review frame and stayed there. A returned box does not establish correct identity.
- **KCF:** returned only 12 boxes, losing the initial target early.
- **NanoTrack v2:** returned boxes for all 1,315 frames. Visual review at 16 selected times (8/16/20/28/40/52/62/64/66/68/70/72/74/76/78/82 seconds) showed it following the moving car, including 66–78 seconds where the phone's Vision box stayed on tape. This is promising sampled evidence, not an independently labeled full-frame accuracy score. The reproducible CLI run took 9.69 seconds including video decoding/resizing on this Mac; this is not iPhone throughput or a thermal benchmark.

The exact pair came from [NanoTrack v2 in SiamTrackers](https://github.com/HonglinChu/SiamTrackers/tree/248663fde6bf7c40190cf10ee396d5662919ecd3/NanoTrack/models/nanotrackv2); [NanoTrack's upstream license](https://github.com/HonglinChu/SiamTrackers/blob/248663fde6bf7c40190cf10ee396d5662919ecd3/NanoTrack/LICENSE) is Apache 2.0. Model URLs, commit and hashes are retained in the private experiment's provenance file. The app has **not** adopted OpenCV or these weights. `Tools/TrackingReplay/compare_opencv.py` reproduces the comparison in a separate Python environment, with media/model hashes and explicit scope limits.

Recommended next experiment: port the v2 backbone/head and tracker preprocessing/postprocessing to native Core ML, check numeric agreement against the pinned ONNX reference, then measure sustained performance and thermals on the actual iPhone. Keep motion-based initial acquisition, track masks, size/appearance validation and conservative identity recovery. Add independently labeled occlusion/parked-car/lighting sessions before deciding to replace Vision. Train or fine-tune only if those evaluations show a remaining domain gap. A pretrained single-object tracker does not by itself identify RC cars, support three named cars or solve reacquisition after complete disappearance.


## Adopted native tracker — 0.14.0

NanoTrack v2 is now the production app backend through native **Core ML**, with no OpenCV/Python runtime. The earlier section describes the 0.13 offline experiment; its proposed port is implemented in `NanoTrack.swift`. See `Tools/NanoTrack/README.md` for exact conversion, input/output conventions and replay commands. The immutable template features, motion-based acquisition, geometry mask, independent size guard, bounded recovery and capture-PTS timing remain separate responsibilities. Legacy Vision is an explicit regression backend rather than an automatic substitute on model errors.

Bundled inference retains float32 for the validated numerical baseline. Float16 was explored separately (observed backbone feature max difference about 0.12 on a real crop) and has not been adopted without a separate race/device comparison. Compute-unit `.all` allows Core ML to choose hardware; it does not establish actual Neural Engine/GPU placement or sustained phone throughput.

## Pretrained start/finish proposals

M-LSD 512 large is now bundled through native Core ML for one-shot calibration.
It supplements a successful border proposal only when no color-supported finish
gate exists. This is measured line evidence with topology checks, not semantic
track recognition. The original real corpus improves from 0/15 to 2/15 correct
gates, with 0 incorrect gates across 21 real frames and unchanged boundaries.
Most real frames still require manual finish placement. See
`Tools/MLSD/RESULTS.md` and the pinned license/provenance in `RCVision/Models`.

## Mac course-learning prototype

`Tools/CourseLearning` now generates 170 procedural/derived stress cases, runs
pretrained EdgeTAM and an image-only MobileNetV3 transfer-learning experiment, and
exports a private visual report and a local reviewed-label editor. The frozen
student plus EdgeTAM improves final procedural confirmation IoU 0.547 -> 0.758,
finds 22/24 courses versus 17/24, and rejects all 18 negatives. Only one real
course/viewpoint is available; these are not cross-course real-world accuracy
claims. No student/EdgeTAM weights or Python dependencies are added to the app.
Finish-line selection is still a separate unresolved problem. See
`Tools/CourseLearning/RESULTS.md` for train/test membership, failed experiments,
measured limits and the data required before deployment.
