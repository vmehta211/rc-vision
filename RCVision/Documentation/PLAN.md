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

Camera capture owns device settings; encoder owns processing frequency; HTTP server owns connections. The UI never processes pixel buffers. Frame consumers receive original buffers and timestamps, making future recording/CV independent of MJPEG. Recording and full track calibration have reserved directories and design notes. The initial Vision tracker and lap timer share a native RaceEngine with macOS replay. No tracking limits are imposed by streaming client limits.

Use native Network.framework rather than adding an HTTP dependency. The intentionally small server accepts GET only, closes ordinary HTTP connections, and does not support HTTP/2, TLS, request bodies or remote configuration. It is a trusted LAN prototype; PIN/token authentication is planned for M4. No internet services, router changes or port forwarding.

## Acceptance gates

- Automated: HTTP parsing/framing, configuration validation, bounded mailbox replacement, multiple live socket consumers, snapshot/status/health/resource routes, malformed requests and reconnect.
- Build: generic iOS device, unsigned, with the installed iOS SDK.
- Manual: iPhone 12 Pro Max physical ultra-wide, rotation and locks, two separate browser devices, Safari/Chrome/Firefox, 30-minute 1080p/30 benchmark, memory/thermal observation, Wi-Fi loss/rejoin, free provisioning. 4K and 60 FPS are separate experiments, never assumed sustainable.

## Initial tracking / timing increment

User requested a green box on the live app/stream, followed by a start/finish lap timer, spoken count/time and reset. Implement one manually selected car with native Vision; use normalized top-left coordinates for browser/native selection, and a finite manually drawn tape gate. First crossing arms lap 1; subsequent crossings in the same direction complete laps. Use adjacent capture PTS interpolation with hysteresis and debounce; never bridge lost observations. Use AVSpeechSynthesizer locally on iPhone.

Tracking owns its queue, one active frame and one replaceable pending frame. Retain at most one completed analyzed frame for the stream encoder: its box is drawn onto that exact frame, preventing a trailing box on newer pixels. This adds bounded processing latency and caps annotated stream FPS at tracking FPS (30 nominal, 15 serious, 10 critical), independent of capture configuration. Raw capture pixel buffers remain unmodified for future recording. The native preview uses latest-result shape layers. Discard stale or geometrically invalid results. Reset preserves selected car/line; stop/background suspends the current lap but retains completed history. Camera/format/orientation changes invalidate race geometry.

The only writable web API in this increment is `/api/tracking` (select, line, reset, stop, voice), with bounded JSON requests and browser Origin checks. Camera settings writes remain M3.

## Automatic acquisition and recovery

Use the existing finish-line calibration as a user-supplied driving-area cue for initial acquisition. Downsample original luma/BGRA frames, compensate small camera shifts and exposure changes, and propose compact moving objects. Pair newly occupied and vacated edges to center a small car correctly. Confirm proposals over time before seeding a reusable Vision tracking request. Keep the manual box as fallback, not a prerequisite.

On confidence loss or missing frames, hide the box, retain a coarse appearance/last-position prior, and reacquire automatically. Break lap-crossing continuity for every acquisition. Keep detection memory bounded to one low-resolution previous frame and per-frame scratch arrays. Initial stationary cars require movement; one-car fixed-camera use is the supported scope. No downloaded models, external backend or third-party dependencies. Verify clean, dropped-frame and occluded-image replays before publishing to the user's GitHub repository.
