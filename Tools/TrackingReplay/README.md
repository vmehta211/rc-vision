# Recorded tracking checks

`swift run -c release TrackingReplay VIDEO.mov CONFIG.json OUTPUT.json` runs original decoded recording frames through the same RaceEngine as live capture. The default backend is `nanoTrack`; use `--backend vision` for the legacy baseline. Add `--until END_SECONDS` to end at the actual recorded race stop rather than the video tail. CONFIG is an array of tracking commands (`boundary`, `infield`, `line`). Course draft commands need a current revision and should not be used as a static replay config. Replay video is compressed and sampled; macOS Vision does not exactly reproduce iPhone observations. `--observations LOG.jsonl OUTPUT.json` checks timing from the actual recorded observations without re-tracking.

Add `--event-photos OUTPUT_DIRECTORY` to exercise the same confirmation-photo event selection used on the iPhone. JPEGs include the tracked box, saved boundaries and gate. Replay numbers are movie presentation times relative to movie zero; add the original JSONL `videoTimeZeroCapturePTS` to recover the original capture-clock epoch. Replay sidecars explicitly identify this timebase/source. JSON sidecars preserve the measured event PTS separately from the confirmation-frame PTS; neither an interpolated crossing image nor a position through missing frames is manufactured.

Optional offline OpenCV experiment (separate Python environment; no app dependency):

```
python compare_opencv.py VIDEO.mov LOG.jsonl REPORT.json --tracker csrt
python compare_opencv.py VIDEO.mov LOG.jsonl REPORT.json --tracker kcf
python compare_opencv.py VIDEO.mov LOG.jsonl REPORT.json --tracker nano --models MODEL_DIRECTORY
```

Use the NanoTrack **v2** backbone/head ONNX pair, preserve the upstream commit, exact model hashes and license provenance separately, and never commit user footage or model weights. The command initializes once from the first measured acquisition and writes normalized boxes/timestamps. It does not implement the app's motion reacquisition, track mask or race logic. A tracker returning a box is not proof that the box follows the intended car. Review identity, parked-object switches, scale drift and missed observations against independently labeled frames before integrating a candidate. Mac throughput is not sustained iPhone throughput. App deployment uses native Swift/Core ML NanoTrack with no third-party runtime. See `Tools/NanoTrack/README.md` for the pinned conversion and parity checks.
