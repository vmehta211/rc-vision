# Measured Mac course-learning results

Mac-only prototypes. No new weights or runtime packages are enabled in the iOS app.
All source images, reference geometry, trained weights and raw reports stay private
under ignored `edit/course-learning/`. See `README.md` for reproduction and labeling.

## Stress corpus

170 generated/derived cases across three suites:

- Discovery: 48 procedural positive scenes, 20 transformed captured frames,
  18 negative/ambiguous scenes (86 total).
- Earlier new-layout evaluation: 24 procedural positives, 18 negatives (42).
- Final confirmation: 24 procedural positives, 18 negatives, with new floor
  colors and varied rug dimensions/textures after freezing the classifier (42).

Nine procedural layout families include chicanes, hairpins, switchbacks, offset
islands, a pentagon, a kidney and a hook. Cases vary viewing transforms, eight
lighting/color conditions, tape colors, shadows, glare, blur, parked-car occlusions,
floor seams, furniture, rugs, cables, clutter and multiple plausible courses.
Captured derivatives preserve the parent recording's group/split; they are not new
independent captures. These renderings are stress tests, not photorealistic proof
of real-world generalization. The final report also includes the 21 original
positive captured frames and nine room crops for 200 review cases total.

## Models and iterations

1. Pretrained EdgeTAM with automatic points/mask prompts from the current contour
   detector: original real-frame mean overlap improves 0.761 -> 0.797. It still
   depends on a successful initial contour and sometimes excludes too much lane.
2. ImageNet-pretrained MobileNetV3 Small with a new three-class decoder and
   course-presence head: short 240-step pilot, then a 1,200-step 192px fine-tune.
   Encoder warm-up is frozen; last blocks then use a lower learning rate.
3. The longer model accepts discovery rugs. Move those three *discovery* failures
   explicitly into training and fine-tune only the presence head. Geometry
   parameters remain bitwise unchanged. Select the classifier on grouped validation
   and hard-negative fit, not the final confirmation set. Training loads no test labels.
4. Multiple sizeable infield components cause abstention. Optional pretrained
   EdgeTAM refines an accepted student outline using only image evidence and the
   student's automatic prompts. No reference coordinates enter inference.

The student has 958,852 parameters; the final local checkpoint is 3,958,812 bytes.
The longer training run took about 172 seconds on this Intel Mac; the presence
fine-tune took about 14 seconds. These are observed local training times, not phone
inference, GPU placement, memory, energy or sustained-performance measurements.

## Scores

Driving-area overlap is polygon IoU from the shared Swift TrackBenchmark.
Positive abstentions count as zero; false courses are reported separately.

| Set / candidate | Course overlap | Courses found | False courses |
| --- | ---: | ---: | ---: |
| Discovery: shipping detector | 0.476 | 45/68 | 3/18 |
| Discovery: final student | 0.842 | 67/68 | 0/18 |
| Earlier layout tests: shipping | 0.557 | 17/24 | 4/18 |
| Earlier layout tests: final student | 0.785 | 24/24 | 0/18 |
| Final confirmation: shipping | 0.547 | 17/24 | 2/18 |
| Final confirmation: frozen student | 0.731 | 22/24 | 0/18 |
| Final confirmation: student + EdgeTAM | 0.758 | 22/24 | 0/18 |

Discovery includes training examples; its aggregate is a regression score, not
a generalization claim. Of those positives, 40 are training, eight validation and
20 test (test-only student overlap 0.768). The earlier layout tests were inspected
before hard-negative mining and are not a blind final test. Final confirmation was
generated/evaluated after freezing the final weights and postprocessing; it uses
the same procedural generator family and is not an independent real course.
The two confirmation misses are one course-presence abstention and one invalid-polygon/topology rejection.

On the original 15 positive fixed-view captured frames, final student overlap is
0.929 with 0/9 false courses on room crops. Twelve positives are training images;
the three held-out recording frames score 0.918. They still show the same room,
course and viewpoint. This is useful within-scene evidence, not cross-course proof.
The interactive report uses pixel hashes from the final dataset to mark training,
validation, test and images outside that dataset; it does not call mined failures
held out after they become training data.

## Finish gates remain unsolved

The student predicts course regions, not a semantic start/finish stripe. Applying
the existing unfiltered M-LSD bridge selector to its new real-frame polygons admits
nine incorrect floor-seam gates and no correct ones. That combination was rejected.
A separate generic locally learned ribbon-evidence experiment abstains on all
15 real frames (zero correct/incorrect gates). Neither is enabled in the app.
Better boundaries alone do not justify automatic race gates or lap timing.

## Verification and next decision

Five tool tests pass: polygon validity/vertex bounds, encoder freeze and tensor
shapes, cross-split duplicate-pixel rejection, and label-free inference with a
nonexistent reference path. Report/editor inline JavaScript passes `node --check`.
The legacy M-LSD selector's original output is unchanged after adding course-map
input support. The user-owned `.swiftpm/` directory remains untouched.

The local review page contains 200 cases. A diagnostic contact sheet includes the worst, median and best confirmation overlap improvements, so visible regressions are retained. The page can inspect every frame, toggle reference/baseline/student
outlines and expose regressions. A separate new-photo page allows moving/deleting
points and downloading explicitly reviewed training labels. No label is silently
approved. Independent captured layouts, locations/floors and camera positions are
still needed before a production integration. Finish-strip annotation/training,
Core ML parity, saved-video regressions and physical iPhone validation follow that
collection; this prototype is not a general arbitrary-room course detector yet.
