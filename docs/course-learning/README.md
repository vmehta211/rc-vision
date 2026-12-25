# How RC Vision’s course model was fine-tuned

**Yes: a course model was fine-tuned locally on the Intel Mac.** The starting point was an ImageNet-pretrained MobileNetV3 Small encoder. We added and trained two new heads, then updated the encoder’s last blocks. The result is a **Mac prototype**, not a model deployed to the iPhone.

This page renders directly on GitHub. It requires no JavaScript, local file preview, or running server. Every illustrated scene below is procedural; private home footage and model weights are not published.

## 1. Which model actually changed?

![Architecture: an ImageNet encoder feeds a newly trained region decoder and a course-presence head; optional EdgeTAM stays frozen.](https://raw.githubusercontent.com/vmehta211/rc-vision/ac1fd3b94c6b2377c70500cfcd99b278df8aa66c/docs/course-learning/assets/architecture.png)

| Component | Starting point | What we did |
| --- | --- | --- |
| MobileNetV3 Small encoder | ImageNet-pretrained visual features | Froze it initially; later fine-tuned blocks 9 onward with a smaller learning rate. |
| Region decoder | New, randomly initialized weights | Trained it to label outside, driving surface and infield. |
| Course-presence head | New, randomly initialized weights | Trained a course/no-course decision; later retrained it on hard negatives. |
| EdgeTAM | Pretrained checkpoint | Used it for optional region refinement; **did not fine-tune it**. |
| NanoTrack / M-LSD | Existing pretrained checkpoints | **Did not fine-tune either model**. |

Training a new head on frozen features is *transfer learning*. Updating the pretrained encoder’s weights is the *fine-tuning* step. We did both. The student has **958,852 parameters**.

[Model definition](../../Tools/CourseLearning/model.py) · [Pretrained checkpoint provenance](../../Tools/CourseLearning/PROVENANCE.json)

## 2. What did it learn from?

![A procedural course image, its known outer/infield outlines, and the actual colored pixel-label mask used for training.](https://raw.githubusercontent.com/vmehta211/rc-vision/ac1fd3b94c6b2377c70500cfcd99b278df8aa66c/docs/course-learning/assets/labels.png)

The training target is the **driving area**, not just the tape’s color:

| Mask value | Meaning | Training behavior |
| --- | --- | --- |
| `0` | Outside the course | Learn to exclude it. |
| `1` | Driving surface | Learn the region between outer and inner borders. |
| `2` | Infield | Learn to exclude the island inside the course. |
| `255` | Uncertain / occluded | Ignore these pixels in the loss. |

For captured images, masks came from the user-reviewed course geometry. Procedural masks came from the generator’s known geometry. Predictions were **not** silently treated as human-approved labels.

The original dataset contained **116 samples: 70 training, 11 validation, 35 test**. Whole recording sessions and procedural layout families stayed together. Exact duplicated pixels across partitions are rejected. Different recordings of the same physical course are still the **same course**, not independent evidence of generalization.

![Procedural examples showing different layouts, perspective, shadows, colors and negative room scenes.](https://raw.githubusercontent.com/vmehta211/rc-vision/ac1fd3b94c6b2377c70500cfcd99b278df8aa66c/docs/course-learning/assets/stress-cases.png)

Training augmentation applied the same spatial transform to the image and mask: horizontal flips, rotations up to 18°, scale 0.8–1.1, and translation up to 7%. Exposure, channel balance and noise varied separately. This increases variation; it does not create a genuinely new captured room or course.

[Dataset preparation](../../Tools/CourseLearning/prepare_dataset.py) · [Stress-case generator](../../Tools/CourseLearning/make_challenges.py)

## 3. The actual optimization run

![Actual validation mask-overlap and training-loss curves. The first 400 steps freeze the encoder; the remaining 800 fine-tune its last blocks.](https://raw.githubusercontent.com/vmehta211/rc-vision/ac1fd3b94c6b2377c70500cfcd99b278df8aa66c/docs/course-learning/assets/learning-curve.png)

| Phase | Steps in the longer run | Weights that could change |
| --- | --- | --- |
| A — warm-up | 1–400 | New decoder and course-presence head. Encoder frozen. |
| B — fine-tuning | 401–1,200 | New heads plus encoder blocks 9 onward. Earlier blocks and encoder batch-normalization running statistics stayed frozen. |

The run used **192 × 192 inputs**, batches of **6**, and AdamW. Head learning rate: **0.001**. Encoder learning rate: **0.00003**. The loss combined weighted pixel cross-entropy, Dice losses for driving/infield regions, and a smaller course-presence classification loss. Uncertain pixels were masked out.

The first logged validation overlap was **55.37% at step 30**; the final logged value was **87.23% at step 1,200**. These are validation **pixel-mask** scores, not independent-course accuracy or the final polygon benchmark. The chart starts at the first measurement; it does not invent a step-zero result.

An earlier **240-step, 160 × 160 pilot** finished at 68.90%. The longer run changed both resolution and training duration, so that difference is not a controlled test of training duration alone.

[Training code](../../Tools/CourseLearning/train.py) · [Actual numeric log excerpts](training-evidence.json)

## 4. A real failure in the experiment: rugs

![A procedural rug falsely accepted before hard-negative training and rejected afterward.](https://raw.githubusercontent.com/vmehta211/rc-vision/ac1fd3b94c6b2377c70500cfcd99b278df8aa66c/docs/course-learning/assets/hard-negative.png)

The model found course regions, but also accepted rugs as courses. On the illustrated discovery example, its uncalibrated course-presence score changed from **0.683** to **0.048** after classifier retraining. The fixed acceptance threshold is 0.5.

We explicitly moved the **three failed discovery rug examples into training**, and moved a three-image clutter group into validation. The new counts became **70 training, 14 validation, 32 test**. Those rug examples were no longer held out after that move.

The initial validation partition had **11 positives and no negatives**. Its logged zero false-course rate therefore did **not** establish specificity. The revised validation partition had 11 positives and three negatives. That weakness is why the discovery failure mattered.

For this correction, we froze **every geometry weight** and trained only the presence head. The script verified the geometry state stayed **bitwise unchanged**. It ran 180 optimizer steps; checkpoint selection retained the classifier from step 30. The illustrated rug is a **mined training failure**, not an independent test success.

[Hard-negative retraining code](../../Tools/CourseLearning/train_presence.py)

## 5. What did the frozen prototype do afterward?

A new procedural confirmation batch was generated and evaluated after freezing the final classifier and postprocessing. It varied floor colors and rug dimensions/textures. The student’s boundaries were optionally refined by **frozen pretrained EdgeTAM**.

| Final procedural confirmation | Previous detector | Prototype + EdgeTAM |
| --- | ---: | ---: |
| Courses found | 17/24 | **22/24** |
| Mean driving-area polygon overlap | 54.7% | **75.8%** |
| Falsely accepted non-courses | 2/18 | **0/18** |

Abstentions on positives count as zero overlap. The two misses were one course-presence abstention and one polygon/topology rejection. These are **procedural stress-test results**, not proof of accuracy on another real course.

![Worst, median and best confirmation improvements, including a case where the previous detector is more accurate.](https://raw.githubusercontent.com/vmehta211/rc-vision/ac1fd3b94c6b2377c70500cfcd99b278df8aa66c/docs/course-learning/assets/confirmation.png)

The top row deliberately retains the largest overlap regression. A better average does not mean the prototype is better on every image.

There is only **one real course/viewpoint** in the captured data. The three original held-out recording frames scored 91.8% overlap, but they still show that same course and room. We need independently captured layouts, floors, lighting and camera positions before deployment.

**Start/finish detection is still separate and unresolved.** Applying unfiltered M-LSD to the new outlines admitted incorrect floor-seam gates, so that combination was rejected. Better boundaries alone do not justify automatic lap gates.

[Full measured results and rejected experiments](../../Tools/CourseLearning/RESULTS.md)

## 6. Run it or label another example

The [reproducible local walkthrough](../../Tools/CourseLearning/README.md) covers environment setup, generating cases, training, mining failures, scoring and opening the local report. The [new-photo reviewer](../../Tools/CourseLearning/predict_image.py) produces an editable local label page where you can drag points and explicitly approve an annotation.

For the interactive private comparison, open the report through a local HTTP server rather than relying on a chat or GitHub HTML preview:

```sh
cd /path/to/iphone-laptimer
python3 -m http.server 8767 --bind 127.0.0.1
```

Then open **http://127.0.0.1:8767/edit/course-learning/review/index.html** on that Mac. It includes private captured frames, so it remains outside GitHub. GitHub renders this visual walkthrough and its PNG figures directly; it does not execute the report’s HTML as an app.

To reproduce the figures from your local run artifacts:

```sh
uv pip install --python edit/course-env/bin/python matplotlib==3.9.4
edit/course-env/bin/python Tools/CourseLearning/build_visual_guide.py edit/course-learning docs/course-learning
```

The exporter accepts only provenance-checked procedural examples. Numeric training histories are sanitized before publication; raw training IDs, media, local paths and model weights are omitted.
