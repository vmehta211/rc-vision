# Course learning lab (Mac only)

**Start with the [visual fine-tuning walkthrough](../../docs/course-learning/README.md)** for actual training curves, label masks, failure examples and before/after figures that render directly on GitHub.

This is an experiment, not the production detector. It generates difficult course
scenes, trains a compact image-only segmentation model, scores normalized polygons
with the same Swift benchmark, and writes a private interactive comparison.
No cloud training or media upload. No Python packages were added to the iOS app.
Weights, source footage, labels and embedded-image reports remain in ignored `edit/`.

## What we are teaching the model

`model.py` starts with torchvision's ImageNet-pretrained MobileNetV3 Small encoder.
A small decoder predicts three pixel classes: outside (0), driving surface (1),
infield (2). Uncertain/occluded labels (255) do not contribute to the loss.
A separate presence head predicts whether a course exists. It does not name cars,
identify a finish stripe, or reconstruct unobserved boundaries reliably.

This is supervised transfer learning. First freeze the encoder and train the new
head. Then unfreeze the last encoder blocks with a smaller learning rate. We also
tried pretrained EdgeTAM without training, using prompts from automatic proposals,
never the reference labels. The pretrained model often recognizes the whole floor;
segmentation alone does not establish the intended racing layout.

## Reproduce the lesson

```
uv venv --python 3.11 edit/course-env
uv pip install --python edit/course-env/bin/python -r Tools/CourseLearning/requirements.txt
swift build -c release --product TrackBenchmark

# 86 cases: 48 procedural positives, 20 transformed captures, 18 negatives.
edit/course-env/bin/python Tools/CourseLearning/make_challenges.py edit/course-learning/challenges --real-manifest edit/track-benchmark/manifest.json
.build/release/TrackBenchmark --run edit/course-learning/challenges/manifest.json edit/course-learning/challenge-baseline --mode adaptive

# Render 0/1/2/255 training masks from approved real labels or procedural truth.
edit/course-env/bin/python Tools/CourseLearning/prepare_dataset.py edit/course-learning/dataset edit/track-benchmark/manifest.json edit/light-retest/manifest.json edit/light-retest/holdout-manifest.json edit/course-learning/challenges/manifest.json

# Short learning experiment, followed by a longer fine-tune at higher resolution.
edit/course-env/bin/python Tools/CourseLearning/train.py edit/course-learning/dataset/dataset.json edit/course-learning/pilot --steps 240 --allow-single-course-lesson
edit/course-env/bin/python Tools/CourseLearning/train.py edit/course-learning/dataset/dataset.json edit/course-learning/pilot-v2 --steps 1200 --size 192 --allow-single-course-lesson

# Inference opens images only, then the independent Swift scorer opens labels.
edit/course-env/bin/python Tools/CourseLearning/infer.py edit/course-learning/challenges/manifest.json edit/course-learning/pilot-v2/best.pt edit/course-learning/student-v2-stress
.build/release/TrackBenchmark --run edit/course-learning/challenges/manifest.json edit/course-learning/student-v2-stress-score --mode adaptive --predictions edit/course-learning/student-v2-stress/predictions.json
```

The single-course flag is deliberate: we have only one real course/viewpoint.
Repeated frames can teach this room while failing elsewhere. `memorization_control.py`
demonstrates the trap: copying one known layout scores perfectly on fixed-view
positives, but also claims a course exists in every negative image. It is an
explicit evaluation control, never an automatic prediction candidate.

## Learn from a failure: hard-negative mining

The longer model learned good geometry but accepted rugs as courses. We explicitly
moved the failed *discovery* rug group into training, and added a separate negative
validation group. Those rug images are no longer held out. `train_presence.py`
trains only the presence head and asserts all geometry weights stay bitwise equal.

```
edit/course-env/bin/python Tools/CourseLearning/prepare_dataset.py edit/course-learning/dataset-hard-negatives edit/track-benchmark/manifest.json edit/light-retest/manifest.json edit/light-retest/holdout-manifest.json edit/course-learning/challenges/manifest.json --mine-negative-group negative-family-rug --validation-group negative-family-clutter
edit/course-env/bin/python Tools/CourseLearning/train_presence.py edit/course-learning/dataset-hard-negatives/dataset.json edit/course-learning/pilot-v2/best.pt edit/course-learning/pilot-v3-presence

# Fresh cases after freezing the final checkpoint and postprocessing.
edit/course-env/bin/python Tools/CourseLearning/make_challenges.py edit/course-learning/confirmation --suite confirmation --seed 19502
edit/course-env/bin/python Tools/CourseLearning/infer.py edit/course-learning/confirmation/manifest.json edit/course-learning/pilot-v3-presence/best.pt edit/course-learning/student-v3-confirmation
.build/release/TrackBenchmark --run edit/course-learning/confirmation/manifest.json edit/course-learning/confirmation-baseline --mode adaptive
.build/release/TrackBenchmark --run edit/course-learning/confirmation/manifest.json edit/course-learning/student-v3-confirmation-score --mode adaptive --predictions edit/course-learning/student-v3-confirmation/predictions.json
```

An earlier `--suite lockbox --seed 9501` batch was evaluated before hard-negative
mining. It is not an untouched final test. `confirmation` uses new room floor
colors and rug dimensions/textures after the classifier is frozen. All are still
procedural scenes. Do not retune using confirmation scores and continue calling
them a blind test. Add another genuinely new set before the next iteration.

## Look at the failures

```
edit/course-env/bin/python Tools/CourseLearning/report.py edit/course-learning/review --dataset edit/course-learning/dataset-hard-negatives/dataset.json --training edit/course-learning/pilot-v2/training.json --suite Discovery edit/course-learning/challenges/manifest.json edit/course-learning/challenge-baseline/results.json edit/course-learning/student-v3-stress-score/results.json edit/course-learning/student-v3-stress/predictions.json --suite Fresh-cases edit/course-learning/confirmation/manifest.json edit/course-learning/confirmation-baseline/results.json edit/course-learning/student-v3-confirmation-score/results.json edit/course-learning/student-v3-confirmation/predictions.json
open edit/course-learning/review/index.html
```

The report embeds private images. Serve it through localhost for a reliable interactive preview; chat and GitHub file previews may not execute its JavaScript. A first-frame static fallback remains visible without JavaScript. Toggle
reference/shipping/student outlines, inspect regressions, and filter out training
and validation cases using the final dataset's pixel hashes. Imported scorer
`processingMS` measures JSON handling, not neural inference; read the separate
`inference.json` files for measured Mac model/postprocessing timings.

## Add real data before considering deployment

Capture independent layouts and camera positions, multiple rooms/floor materials,
warm/dim/backlit scenes, people/parked cars, and negative rooms with rugs/cables.
Use a stable `courseID` on real manifest cases and keep an entire course/location out of training and validation. With multiple real course IDs the preparation tool groups by course and rejects course leakage; `--validation-course ID` chooses the validation course. A practical initial
collection is 5–10 genuinely different layouts with 10–20 well-spaced images each,
plus a similar number of negative scenes; that is a starting collection target,
not a claim that any fixed sample count is sufficient.

Annotate outer/infield separately, uncertain occlusions explicitly, and the finite
start/finish strip separately. Review model-assisted labels manually; do not score
model-generated labels as human truth. Add `.rcframe` images and approved reference
JSON to a version-1 TrackBenchmark manifest; keep all derivatives from a recording
in the same group. The preparation tool rejects cross-split identical pixels and
session leakage. It refuses to silently train a release candidate with fewer
than three real courses; the explicit lesson override labels the output accordingly.

Training masks are derived from geometry for convenience. Pixel-exact visible
border and finish-strip labels will be needed to assess finer boundary accuracy.
The current model is a Mac prototype: export parity, saved-video calibration/race
regressions, memory limits and physical iPhone validation remain deployment gates.

## Optional EdgeTAM experiment

Use the official Apache-2.0 repository at commit
`7711e012a30a2402c4eaab637bdb00a521302c91`, including its bundled
`checkpoints/edgetam.pt` (SHA-256 in `PROVENANCE.json`).

```
edit/course-env/bin/python Tools/CourseLearning/edgetam_experiment.py MANIFEST BASELINE_REPORT_OR_COURSE_MAP edit/edgetam-upstream OUTPUT --mode combined
```

The upstream package requests newer PyTorch than the last Intel Mac wheels. This
experiment used 2.2.2 for CPU image inference only, with observed successful strict
checkpoint loading. It is not support for the upstream video/training APIs. The
script skips a redundant ImageNet backbone download because the full EdgeTAM
checkpoint already supplies every weight. The upstream code is unmodified.
Model confidence is not ground-truth overlap or calibrated safety confidence.

## Future work

- Independent captured-course validation and user-reviewed label collection.
- Explicit finish-strip/endpoint supervision; course masks do not solve lap gates.
- Temporal consistency during setup and camera-move invalidation.
- Reject multiple plausible courses or ask the user to select one.
- Native Core ML export only after stable regression gains and device validation.

## Try a new photo and make a reviewed label

```
edit/course-env/bin/python Tools/CourseLearning/predict_image.py /path/to/photo.jpg edit/course-learning/pilot-v3-presence/best.pt edit/course-learning/new-photo
open edit/course-learning/new-photo/review.html
```

The local page lets you drag points, add/delete vertices, draw the finite gate,
mark an uncertain region, and download a label after checking the review box.
It does not alter the phone or automatically accept the model's draft as truth.
Keep the generated `image.rcframe`; attach the reviewed JSON as `reference` and
its uncertainty polygon(s) as `ignored` in a private benchmark case. Use a new
session ID and a stable real `courseID`. The generated photo manifest intentionally
has no reference until you review it; do not score it as a negative example just
because it is unlabelled.

`select_finish.py` is an additional Mac experiment: locally sampled border ribbon
families filter M-LSD proposals without assuming a fixed tape color. Its results
must be scored separately; a better course outline can admit new, incorrect floor
seam gates. The unfiltered M-LSD/student combination was rejected for that reason.
No experimental finish selector is enabled in the app.

Verify the tool invariants with:

```
edit/course-env/bin/python Tools/CourseLearning/tests.py
```
