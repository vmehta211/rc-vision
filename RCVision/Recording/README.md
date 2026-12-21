# Recording extension point (M5)

Implement a FrameConsumer using original TimestampedFrame pixel buffers and presentation CMTime. Use AVAssetWriter/VideoToolbox for hardware H.264/HEVC at capture resolution. Bound writer backpressure; retain original timestamps in a JSON sidecar, track storage and expose downloads through a later authenticated server route. Replay should emit the same timestamped-frame contract used by live capture. No recording implementation exists in M1/M2.
