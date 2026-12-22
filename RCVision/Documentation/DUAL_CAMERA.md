# Dual-camera feasibility and integration requirements

Status: simultaneous capture has been tested on the paired iPhone. Racing still uses one selected camera; calibrated dual-camera tracking is not implemented.

## Device evidence

The phone reports support for the physical rear ultra-wide/wide pair through `supportedMultiCamDeviceSets`. Both have MultiCam-capable formats, including 720p at 15 FPS. Their reported horizontal field of view for 1080p formats is approximately 106.12° and 68.64° respectively.

Sequential snapshots at the fixed tripod position show that the wide camera includes the cross-track start/finish strip in more detail. Its narrower view omits substantial portions of the course, so the ultra-wide must remain the overview camera. These are local private assessment images and are not committed.

A two-second native `AVCaptureMultiCamSession` diagnostic ran both physical lenses simultaneously with independent 720p/15 outputs and explicit connections. The wide output delivered 31 frames at 14.999 FPS and ultra-wide 29 frames at 15.001 FPS. The session reported hardware cost 0.50 and system pressure cost approximately 0.334. Those are capture-session resource estimates, not CPU/GPU utilization percentages or a sustained thermal benchmark. No Vision analysis, stream encoding or recording was attached to the probe outputs.

The selected single-camera session resumed at its original 1080p/30 setting after the diagnostic. Saved course, results and camera/audio/recording preferences were verified unchanged.

## Available diagnostic API

`GET /api/camera/capabilities` includes `multiCamera`: device support, allowed rear device combinations, MultiCam-capable formats and the last probe result. It explicitly reports that racing capture/fusion is not active.

`POST /api/control` with `{"action":"probeMultiCamera"}` requests a two-second test while the race is stopped. It briefly pauses the selected feed, captures only scalar frame counts/dimensions/PTS/rates, and restores the original camera. Poll `multiCamera.probeStatus` and `lastProbe` for completion; HTTP 202 acknowledges the request, not success. Camera mutations and race commands are rejected during the test. No microphone is used and no diagnostic video is stored. Hardware costs over 1.0 reject the test; missing output frames report failure. Normal single-camera capture remains the production path.

## Required before using the second view for laps

1. Keep the ultra-wide as the authoritative course view. Use the wide lens only inside its overlapping, validated track region.
2. Calibrate the floor-plane relationship between the views, with independent validation points and a bounded error threshold. Account for differing lens distortion/crop and the car's height above the floor. Offer calibration through the web UI; do not assume two lenses share normalized coordinates. Invalidate the mapping after lens/format/orientation/stabilization/pose changes.
3. Preserve camera ID, capture PTS and host arrival per buffer. Bound pending work separately per source and reject stale/out-of-order results. Pair observations by their capture times; never assume callbacks or first frame timestamps are synchronized. Do not fabricate positions or line intersections during missing observations.
4. Associate the same known moving car in both views using mapped position plus appearance/size and motion evidence. A helper must not attach to a parked truck. Uncertain source handoffs must break crossing continuity; keep one authoritative lap clock and boundary monitor.
5. Save source/calibration/time mappings and bounded raw debug data for both views, then replay the same fusion path used live. Validate real crossings, false positives, loss/recovery and disagreement before allowing helper measurements to affect lap records.
6. Benchmark at least a sustained driving session with capture, both analyses, streaming and armed recording together. Measure analysis throughput and latency separately from capture FPS. Disable/throttle the helper first under pressure, keeping the primary course geometry stable. The short capture-only probe does not establish sustainable dual-vision performance.

## Apple references

- [AVCaptureMultiCamSession](https://developer.apple.com/documentation/avfoundation/avcapturemulticamsession)
- [Supported camera combinations](https://developer.apple.com/documentation/avfoundation/avcapturedevice/discoverysession/supportedmulticamdevicesets)
- [Frame-rate resource override](https://developer.apple.com/documentation/avfoundation/avcapturedeviceinput/videominframedurationoverride)
- [System pressure cost](https://developer.apple.com/documentation/avfoundation/avcapturemulticamsession/systempressurecost)
