# RC Vision implementation plan and decisions

## Environment verified 2026-12-20

2019 Intel Mac: macOS 26.7.1, x86_64. Xcode 26.6 (17F113) Universal installed at /Applications/Xcode.app. Swift 6.3.3; iOS device and Simulator SDKs 26.5. First-launch setup completed. Minimum deployment target: iOS 16.0. Swift language mode 5 avoids introducing Swift 6 actor migration into this milestone. No third-party dependencies.

## M1 — native camera

1. Discover physical rear ultra-wide and wide cameras and supported 720p/1080p/4K at 15/30/60 FPS combinations.
2. Default to physical ultra-wide 1080p/30, show an explicit fallback if absent.
3. Configure the session on its own serial queue; show an AVCaptureVideoPreviewLayer. Support device orientation, exposure bias/lock, focus and white balance lock, stabilization off/standard where available.
4. Preserve presentation CMTime and monotonic host arrival time with original CVPixelBuffer. Distribute to independent consumers with a single pending frame each.
5. Show permission, interruption and runtime error states; stop capture in background, restart on foreground.

## M2 — local streaming

1. Encode JPEG on a serial Core Image/Metal consumer; independent size, FPS and quality. Encode once and fan out immutable data.
2. Network.framework HTTP/1.x server on Wi-Fi port 8080, configurable in app. Bound headers, socket count, request lifetime and one send in flight per stream.
3. Bundle a responsive viewer without external scripts, fonts or assets. Serve MJPEG, current-stream snapshots, health and read-only settings/capabilities/status JSON. POST settings is M3.
4. Display Wi-Fi IPv4 URL and QR code, advertise Bonjour, restart listener after Wi-Fi changes. Pause in background. Include thermal stream throttling as a small reliability safeguard; M4 acceptance remains separate.
5. Test the portable core on macOS and compile the app for a generic iPhone; document physical acceptance separately.

## Boundaries

Camera capture owns device settings; encoder owns processing frequency; HTTP server owns connections. The UI never processes pixel buffers. Frame consumers receive original buffers and timestamps, making future recording/CV independent of MJPEG. Debug recording is an independent bounded original-frame consumer; full track calibration remains reserved. The initial Vision tracker and lap timer share a native RaceEngine with macOS replay. No tracking limits are imposed by streaming client limits.

Use native Network.framework rather than adding an HTTP dependency. The intentionally small server accepts GET plus bounded JSON POST tracking commands, closes ordinary HTTP connections, and does not support HTTP/2, TLS or remote camera configuration. It is a trusted LAN prototype; PIN/token authentication is planned for M4. No internet services, router changes or port forwarding.

## Acceptance gates

- Automated: HTTP parsing/framing, configuration validation, bounded mailbox replacement, multiple live socket consumers, snapshot/status/health/resource routes, malformed requests and reconnect.
- Build: generic iOS device, unsigned, with the installed iOS SDK.
- Manual: iPhone 12 Pro Max physical ultra-wide, rotation and locks, two separate browser devices, Safari/Chrome/Firefox, 30-minute 1080p/30 benchmark, memory/thermal observation, Wi-Fi loss/rejoin, free provisioning. 4K and 60 FPS are separate experiments, never assumed sustainable.

## Initial tracking / timing increment

User requested a green box on the live app/stream, followed by a start/finish lap timer, spoken count/time and reset. Implement one manually selected car with native Vision; use normalized top-left coordinates for browser/native selection, and a finite manually drawn tape gate. Initially the first crossing armed lap 1; the practice-lap increment below supersedes that behavior. Thereafter, subsequent crossings in the same direction complete laps. Use adjacent capture PTS interpolation with hysteresis and debounce; never bridge lost observations. Use AVSpeechSynthesizer locally on iPhone.

Tracking owns its queue, one active frame and one replaceable pending frame. Retain at most one completed analyzed frame for the stream encoder: its box is drawn onto that exact frame, preventing a trailing box on newer pixels. This adds bounded processing latency and caps annotated stream FPS at tracking FPS (30 nominal, 15 serious, 10 critical), independent of capture configuration. Raw capture pixel buffers remain unmodified for future recording. The native preview uses latest-result shape layers. Discard stale or geometrically invalid results. Reset preserves the line and restarts practice/acquisition; stop/background suspends the current lap but retains completed history. Camera/format/orientation changes invalidate race geometry.

The only writable web API in this increment is `/api/tracking` (select, line, reset, stop, voice), with bounded JSON requests and browser Origin checks. Camera settings writes remain M3.

## Automatic acquisition and recovery

Use the existing finish-line calibration as a user-supplied driving-area cue for initial acquisition. Downsample original luma/BGRA frames, compensate small camera shifts and exposure changes, and propose compact moving objects. Pair newly occupied and vacated edges to center a small car correctly. Confirm proposals over time before seeding a reusable Vision tracking request. Keep the manual box as fallback, not a prerequisite.

On confidence loss or missing frames, hide the box, retain a coarse appearance/last-position prior, and reacquire automatically. Break lap-crossing continuity for every acquisition. Keep detection memory bounded to one low-resolution previous frame and per-frame scratch arrays. Initial stationary cars require movement; one-car fixed-camera use is the supported scope. No downloaded models, external backend or third-party dependencies. Verify clean, dropped-frame and occluded-image replays before publishing to the user's GitHub repository.

## Editable selections, moving-car practice and debug recording

Native and browser selections now remain editable drafts: move/resize a box, drag either line endpoint or move the whole line, then Apply or Cancel. Applying line changes resets timing/calibration once, not on every drag sample.

Require moving proposals even for a manual selection, then independently validate Vision with recent motion evidence and displacement. Release stationary tracks after approximately 0.75 seconds. The first crossing starts practice; the next starts timed lap 1. Practice accumulates a bounded route/size prior for later recovery. This remains a single-moving-object heuristic rather than semantic RC detection.

Speak setup/search, acquisition/stable loss, practice start/completion, timed starts/results/bests, reset/stop and voice state. A short loss debounce and a bounded speech backlog limit chatter; lap results are not interrupted by another cue. Log requested cues and voice-enable state.

Debug recording starts with active capture and saves silent 1280/15 H.264 plus capture-clock JSONL, independent of MJPEG/CV. Bound frame/event work and writer backpressure. Finalize two-minute segments, size changes, explicit stop and background transitions, with a limited background save task. Retain local files up to the storage guard, expose finalized allowlisted downloads in 64 KiB chunks, and allow native sharing/Files management. Full-resolution recording and authenticated access remain separate milestones.

## Out-of-bounds alert increment

Add `TrackPolygon` validation/containment (including concave simple polygons) and an independent `TrackBoundaryMonitor` in the shared RaceEngine. Configure an outer polygon and optional single editable infield polygon through the same bounded, Origin-checked tracking API. Native/browser tap-to-add drafts support vertex/center dragging, undo and explicit Apply/Cancel. Show orange outlines, red off-course boxes, live state and total incidents.

Use confidently tracked car center with a 0.003 normalized edge band and 0.12 seconds of observed outside dwell. Emit once per excursion and require 0.25 seconds of observed inside dwell to rearm. Break pending confirmation across missing observations/PTS gaps; keep the episode latch across reacquisition to avoid duplicate alerts. Log first observed-outside capture PTS and the phase/lap belonging to that sample. Keep 50 recent incidents plus an uncapped count. Reset preserves geometry, rotation/format changes clear it.

Play a locally generated double buzzer using AVAudioPlayer, independently of speech mute, with Test buzzer controls. Log incidents regardless of audio mute. Do not modify LapTimer, measured times, best laps or lap records with penalties in this increment. Replay must prove lap timing is unchanged by configured boundaries.

## Automatic blue-tape calibration

Detect blue tape once on demand using downsampled native color buffers, local color correction, bounded morphological gap repair and Vision contour hierarchy. Validate/prune simple polygons, retain the main enclosure and an optional central infield, then show a cyan proposal. Explicitly stage edits separately from active boundaries and apply both atomically through RaceEngine. Keep the previous calibration on failure/discard; invalidate stale camera geometry. Use the existing normalized coordinate/editing controls in native and browser interfaces.

The user identifies the cross-track tape joining the borders as start/finish. Detect only a unique, continuously supported cross-strip and keep a manual fallback for unclear/competing strips. Log proposal source PTS/dimensions, bounded repair reach, outcome and processing time. This setup can briefly block analysis on the serial race queue, so run before timed driving; never introduce continuous per-frame color segmentation. Verify connected start-tape topology, warm lighting, short/large gaps, one-outline courses and wrong/solid-blue scenes, plus explicit review/apply/failure behavior and a real-clip replay.

## Cross-track start/finish increment

Extend a tape proposal with an optional finite gate. Suppress parallel border pixels, use bounded pixel-space Hough/PCA fitting and validate continuous raw blue support between intersections with outer/infield boundaries. Reject unsupported or ambiguous candidates. Show a pink proposed gate with endpoint/center editing; apply it with the course only on Use detected track. A newly applied gate resets lap history and practice; unchanged boundary-only applications retain an existing manual gate. Verify first crossing begins practice, second starts timed lap 1, and subsequent crossings complete timed laps. Keep the moving-car detector, capture-PTS timing, finite-segment rules and absence of penalties unchanged.
