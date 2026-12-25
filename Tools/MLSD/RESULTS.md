# Saved-frame M-LSD result

Release benchmark, source recording frames at <=640px. These are repeated views
of one household course, not independent tracks or a claim of general accuracy.
No training or reference coordinates enter model inference or gate selection.

| Corpus | Before correct gates | Native Core ML correct gates | Incorrect gates after |
| --- | ---: | ---: | ---: |
| Original real footage (15 positive, 9 room crops) | 0/15 | 2/15 | 0 |
| Brighter-room footage (6 positive) | 0/6 | 0/6 | 0 |
| Procedural fixtures (7 positive, 6 negative) | 7/7 | 7/7 | 0 |

All outer/infield coordinates and drivable IoU are unchanged. All 15 negative
cases remain rejected. Real gate endpoint errors are 4.21px and 1.09px against
the user-approved reference, within the existing 10px/15-degree criterion.
The two correct proposals occur in different recording sessions. This is a small
safe increase in coverage; 19/21 real frames still need manual finish placement.

Four official FP32 checkpoints were tried (320/512, tiny/large). The initial
320-pixel filters admitted an incorrect gate; a relaxed endpoint-only experiment
also admitted wrong gates and was rejected. The tiny 512 model admitted a wrong
gate in brighter footage. The large 512 model with finite supported bridges,
corner protection, lane containment and ambiguity abstention is bundled.
The final native path uses bilinear float RGB resize, so its results above were
measured independently of the upstream area-resized Python inference experiment.
The original raw-evidence audit found a near-reference segment in 15/15 frames;
that is evidence recall, not automatic finish-line success. Border simplification
and ambiguous markings still limit reliable automatic selection.

These fixtures informed the experiment; do not present the final aggregate as
an untouched external holdout. Additional courses/viewpoints are still needed.

Core ML FP32 dense-output comparisons against original TFLite on gray, pattern
and seeded noise all passed: maximum score error 0.00000354, maximum displacement
error 0.0373 map pixels (<=0.094 source pixel at 640px). Tolerances: score 0.002,
displacement 0.1 map pixel. Original dense channels 7 and 8–11 are preserved.

On the development Intel Mac, original real-frame mean complete scan was 1.146s
before versus 1.386s with M-LSD, including negative cases. Brighter heldout scans
averaged 3.973s including contour work and model load/compile. These are setup
latencies, not iPhone timings or sustained racing-performance measurements.
The model runs only for a successful staged boundary scan lacking a finish gate;
it does not continuously run or change saved/active geometry.

Reproduce with `Tools/MLSD/README.md`. Full frame galleries/reports and exact
source/reference/executable hashes remain private under `edit/mlsd-test/`.
Native reports: `native-real`, `native-light-development`, `native-light-heldout`,
`native-synthetic`. Baselines use `--without-mlsd`. No private footage is committed.
