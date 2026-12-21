# Initial single-car tracking and lap timing

`CarTracker` uses a user-selected normalized box and Apple Vision's accurate sequence tracker on original camera CVPixelBuffers. It hides low-confidence/lost detections rather than guessing a new object. A fixed camera is required. This is one selected car; detection, automatic reacquisition and multiple identities are future work.

`LapTimer` observes the tracked car center against a user-drawn finite start/finish segment. The first crossing starts timing; later crossings in the same direction complete laps. It interpolates camera presentation timestamps, debounces crossings for two seconds, applies a 0.003 normalized hysteresis band, and rejects crossing continuity after tracking gaps over 0.3 seconds. The last 20 lap records are retained; total count has no 20-lap cap.

`RaceEngine` is shared by the app and `TrackingReplay`, so offline tests exercise the shipping tracker and timing algorithm. It has no dependencies on streaming JPEGs. The app's `RaceTrackingConsumer` owns one in-flight and one pending original frame, interleaves commands and limits tracking to 30 FPS (15 serious / 10 critical thermal pressure). It retains at most one completed analyzed frame to pair stream overlays with their exact source pixels; annotated stream FPS is therefore capped at tracking FPS. Stale/geometry-mismatched overlays are hidden. Camera/format/orientation changes invalidate the selected geometry.

`TrackingOverlay` draws a green box and yellow finish line onto the JPEG encoding CIImage only. Camera pixel buffers stay untouched for future recording/CV. The native preview uses separate shape layers with matching normalized coordinates. Voice announcements use AVSpeechSynthesizer on the iPhone; browser commands toggle that voice, not browser speech.

Replay a local recording using `swift run TrackingReplay INPUT.mov CONFIG.json OUTPUT.json`. Config is an array of tracking commands, such as `select` with top-left normalized `box` and `line` with endpoints `a` and `b`. No footage or source-specific coordinates are embedded in the app.
