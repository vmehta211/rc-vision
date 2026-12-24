# Physical-device replay comparison

`ReplayBenchmark` uses a separate RaceEngine and AVAssetReader on one serial worker. It never feeds replay buffers into the camera, live display, stream, audio or debug/photo recorder. Source video and its paired JSONL must be finalized allowlisted recorder files. The input parser obtains the recorded course/gate, video-zero capture mapping and last actual race frame from that log; the post-Stop recording tail is excluded. Both source files are SHA-256 fingerprinted. Every pass decodes the same original recorded frames into BGRA and passes original capture-epoch timestamps to RaceEngine.

For comparable process memory, launch a **fresh app process per trial** with `--rcvision-benchmark-only`. This sets camera/stream/recording off, dims the app and skips production NanoTrack preloading. Vision trials therefore do not retain NanoTrack models from an earlier run. Normal launches retain the production NanoTrack backend. This mode is a local diagnostic launch argument, not a live tracker switch or model-failure fallback. Snapshot live course/results/settings before changing processes and restore them after a normal relaunch.

```
xcrun devicectl device process launch --terminate-existing --device DEVICE_ID com.rcvision.camera --rcvision-benchmark-only
```

After `/api/status` reports `benchmarkMode=true`, invoke the existing same-origin control route:

```
POST /api/control
{"action":"replayBenchmark","name":"FINALIZED_RECORDING.mov","backend":"nanoTrack","cycles":2}
```

Use `backend:"vision"` for the explicit legacy baseline. Read progress and the final bounded scalar report at `GET /api/benchmark`. `{"action":"cancelReplayBenchmark"}` cancels between frames or short pacing waits. Source files and live controls cannot be changed during a run. Backgrounding cancels, and critical thermal state aborts. Reports are stored locally under TrackerBenchmarks with independent retention of the latest 12 regular report files; recording deletion does not target them.

Each trial performs:

1. An unmeasured full-video warm-up, including model preparation.
2. One uncapped pass for end-to-end replay capacity. This includes video decoding, motion detection, tracking and lap logic; frame processing milliseconds measure RaceEngine only.
3. A bounded cooldown (up to 180 seconds), aiming for 15 continuous seconds in Nominal thermal state before the paced phase. Record the actual starting category even if that target cannot be reached.
4. One to three real-time source-PTS-paced passes, preserving every input frame. The saved test footage is 15 FPS; sustained replay delivery is distinct from uncapped capacity and full live-camera performance.

CPU uses process user+system CPU time divided by monotonic elapsed time; **100% equals one core**, so values may exceed 100%. Memory reports baseline resident size plus sampled peak resident/physical-footprint MiB. Sampling is quarter-second for memory and roughly one second for environment/CPU history; these are sampled peaks, not an external system-wide memory/power profiler. GPU/ANE utilization and power draw are not inferred from CPU percentage. Battery level/state, charging, display brightness, Low Power Mode, iOS version and hardware ID accompany the trial. Charging readings must not be interpreted as battery drain. Heat is Apple's categorical ProcessInfo thermal state, **not degrees Celsius**; equal categories do not prove equal temperatures.

Use counterbalanced trials (NanoTrack → Vision → Vision → NanoTrack), identical source hashes/settings and comparable starting thermal categories. Report tracking coverage/loss/lap outcomes alongside resources: a tracker that loses the car can consume less work without being a better tracker. Preserve each raw report privately and distinguish this replay-only test (camera/JPEG/audio/recording paused) from a sustained driven race with streaming enabled. After comparison, relaunch normally and verify saved course/results/settings and production NanoTrack readiness are restored.
