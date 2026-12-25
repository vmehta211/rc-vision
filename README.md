# RC Vision

**Course-model training:** [Visual fine-tuning walkthrough](docs/course-learning/README.md) — actual learning curves, label masks, hard-negative mining and procedural before/after examples.

A native iPhone camera and local Wi-Fi MJPEG viewer for RC tracks. M1 (camera) and M2 (network streaming) are implemented, with automatic moving-car tracking, an untimed practice lap, spoken lap timing and local debug video/logs. No cloud, paid developer membership, external server, or third-party packages are needed.

Default: physical rear **0.5× ultra-wide**, **1920×1080 at 30 FPS**, JPEG stream up to 1920 pixels on the long edge at 30 FPS, quality 70%, HTTP port **8080**. These are settings and benchmark targets, not measured sustained performance claims.

## Install on your iPhone

1. Open `RCVision.xcodeproj` in Xcode 26.6 or a compatible newer version. This project targets **iOS 16+**. This Intel Mac has Xcode 26.6 and the iOS 26.5 SDK.
2. In **Xcode → Settings → Apple Accounts**, add your free Apple Account.
3. Select the **RCVision** target → **Signing & Capabilities**, enable automatic signing and choose your **Personal Team**. If the bundle ID is unavailable, change `com.rcvision.camera` to a unique identifier.
4. Connect and unlock the iPhone, accept **Trust This Computer**, and enable **Settings → Privacy & Security → Developer Mode** if requested. A restart may be required.
5. Select the physical iPhone as the run destination and press **Run**. Approve any developer certificate trust prompt in iPhone **Settings → General → VPN & Device Management**.
6. Allow **Camera** and **Local Network** access. Connect the browser device to the same Wi-Fi. Open the displayed `http://<iPhone-IP>:8080/` URL or scan its QR code.

A free provisioning profile expires periodically (typically seven days); run from Xcode again to renew it. Once installed, streaming needs only the iPhone and Wi-Fi: disconnect the Mac. Keep the app in the foreground. Car following uses bundled Core ML NanoTrack v2 after motion confirms the moving target. Screen locking and backgrounding pause camera capture; **Dim screen** keeps the app open with a dark overlay and turns on automatically when a session starts. Restore it by tapping the phone or using Device → Audio & screen in the web UI.

## Home Screen and fullscreen racing

Tap **Install** in the web page header for the step-by-step iPhone Home Screen guide for Safari. The shortcut uses the RC Vision icon and opens the local viewer in an app-style window. Keep the camera iPhone’s native app open and both devices on the same Wi-Fi; the shortcut needs that camera online. If its address changes, add the updated address again. Steps follow [Apple’s Safari guide](https://support.apple.com/en-ie/guide/iphone/iphea86e5236/ios).

**Fullscreen** includes a live lap timer, completed timed-lap count, current race phase, and **Start / Stop / Reset** controls. These use the same phone state and capture clock as the Race tab. Reset asks before ending the session and clearing lap/timer/bounds results; saved recordings and course geometry remain. Start again for fresh practice and the countdown. The controls stay available in portrait and landscape, including the iPhone fullscreen fallback.

## Track a car and time laps

1. Fix the camera in its final position and open the phone’s web URL. The browser has **Track**, **Race**, **Device** and **Recordings** tabs. Setup is quiet: saving geometry does not start tracking.
2. In **Track**, choose **Detect track**. Review the outer boundary, infield and cross-track start/finish in an unsaved draft. Select a shape, drag points/endpoints or its center, click an edge to insert a point, or select a point and **Delete point**. **Delete shape** removes a bad outline or gate completely. Touch handles have larger hit areas; image selection, native image dragging and long-press copy are disabled in the viewer. While editing, pinch with two fingers to zoom up to 6× and move both fingers to pan; use one finger to edit points. **Fit view** resets the view. The image and geometry stay aligned, and zoom never changes saved coordinates, camera capture or recordings. **Undo/Redo**, **Redraw shape** and **Freeze frame** help correct mistakes. Draw manually if detection is unclear.
3. Choose **Save track** once everything is correct, then **Continue to race → Start session**. Only a start/finish line is required. Move the car near the gate for automatic acquisition; no car box is required. Start/finish and bounds are locked during a session; stop before editing. Saving replaces the whole course atomically and resets lap results. Stale browser drafts cannot overwrite a newer course.
4. The first car-center crossing starts an **untimed practice lap**, learning size and route. Stop just before the line when you return; extra practice passes remain untimed. Once the same tracked car holds still on the approach side for about 0.55 seconds, the phone announces a countdown, says **3, 2, 1**, and plays a distinct **start tone**. Movement or tracking loss cancels the countdown. The first forward crossing **after the tone** starts timed lap 1. Subsequent forward crossings announce a brief **“Lap 3, 10.64”** at a faster speech rate **from the iPhone speaker**, adding “Best” for a new best lap. A 0.30-second audio lead-in lets the speaker wake before the first syllable. Target acquired/lost cues require stable observations and only run in an explicitly started session.
5. **Stop session** cancels the current lap and retains completed results. Expand **Lap results** to reset the counter/timer while stopped. Start again for a fresh practice circuit. Voice and the out-of-bounds buzzer have independent switches.

Automatic acquisition uses downsampled motion/contrast proposals and Apple Vision tracking, entirely on-device. The initial search is restricted to the configured start/finish area to avoid unrelated room motion. After acquisition, lost tracking triggers another search around the last position, expanding over time, with a coarse appearance check. The box hides while searching and returns when the car is reacquired. Under **Tracking help**, **Look for moving car** restarts acquisition; **Manual box** is an optional fallback, to guide acquisition; the selected car must move.

This is a fixed-camera, single-moving-car detector, not a trained semantic car classifier or multi-car identity system. A stationary car is acquired when it moves; people, another vehicle or moving clutter in the driving area can still confuse it. Parked vehicles are excluded from acquisition by motion proposals. A known moving car can keep a valid Vision track through a stop of up to 10 seconds before release; low confidence, abrupt jumps or capture gaps still release it promptly. Staging/countdown has its separate stationary hold. Practice learns a bounded size/route prior to narrow later recovery. A recently seen car has a small, two-second recovery window across nearby tape. Two consecutive nearby motion proposals can correct Vision drift onto tape; recovery still requires motion and appearance/size checks. If Vision briefly weakens, a known car can continue on fresh, uniquely matched motion measurements for up to 0.25 seconds while Vision is restarted. Missing/ambiguous motion, appearance or size changes and capture gaps still stop the track. Frame logs record the source (`vision`, `motion`, or discontinuous `motionCorrection`), raw Vision confidence and loss reason. This reduces some brief losses; blur, occlusion and similar nearby cars can still defeat the tracker. Crossings during tracking gaps are not inferred, and reacquisition clears interpolation anchors while retaining elapsed lap time. During a timed lap, an intersection already observed before a brief loss can be confirmed within 0.20 seconds by two nearby, similarly sized observations beyond the line. Its time stays the original capture-clock intersection. Expired, distant or wrong-side recoveries are rejected; practice and countdown still require continuous observations. Reset if a crossing was missed.

The lap gate uses the **car center**, a finite line segment, a small hysteresis band, the first crossing's direction and a two-second minimum lap interval. Crossing times are interpolated between capture timestamps. Displayed hundredths are not a claim of 10 ms physical accuracy. Camera movement, occlusion, motion blur, perspective, line placement and frame rate affect results. Rotate the phone or change camera/capture mode only before setting up a race; these changes clear the line and race state. Backgrounding stops tracking and cancels the in-progress lap, retaining completed laps and the line. Return to the browser and explicitly start a new session; move the car near the start/finish area.

Annotated streaming is limited to the tracking rate (up to 30 FPS, reduced under thermal pressure) and uses the exact analyzed frame for box alignment. Original capture resolution/FPS stay independently configured. The native preview displays the latest tracking result.

This is one-car tracking, not multi-vehicle identity tracking or full track calibration. Start/finish selection and race history are session-local. Set up again after relaunch.

## Out-of-bounds buzzer

In the browser’s **Track** tab, **Detect track** creates a draft outer boundary, optional infield and a unique cross-track gate. Review and edit every shape before **Save track**. **Cancel** discards the proposal and keeps the saved course. Failed scans preserve saved geometry. If the gate is absent or ambiguous, draw it manually. An incorrect detected gate can be deleted, redrawn or moved like any other shape. The native app also retains its backup setup controls.

Detection runs only on request, using a maximum 640-pixel color image, local lighting correction, paired-side ribbon evidence in observed color families and neutral tones, supported faded borders, optional pink/orange cone bases, limited gap repair and native Vision contours. It ranks at most five bounded evidence hypotheses; the legacy blue cue is optional, not a requirement. Cone markers complement visible borders; this is a layout heuristic, not a trained classifier for arbitrary tracks. After short-gap repair, the proposal removes the known contour padding so outlines stay closer to the observed border. Partial ribbons with insufficient enclosed-floor support are rejected. Start/finish fitting separates disconnected collinear marks instead of combining them into one strip. It does not run calibration on every racing frame. Large gaps, clipped courses, shadows, blue furniture and parked vehicles hiding tape can cause missing/irregular outlines; review those areas before applying. Broad off-center or unusual infield shapes may need manual adjustment. Saved outer/infield geometry also defines the acquisition mask: outside the perimeter and inside the infield are shaded and ignored for new targets, recovery proposals and idle motion-triggered recording. An established car can still cross the mask edge so out-of-bounds alerts work. No outline means no full-course mask; a foot actually inside the driving surface can still confuse this motion-based detector. The proposed polygons and one-shot processing time are included in debug logs. Do this setup before driving timed laps.

For manual browser setup, choose **Draw track manually** and select a shape. Draw 3–32 points for an outer boundary or one infield, or drag to draw the start/finish gate. Crossed or degenerate polygons cannot be saved. Delete the infield before deleting its outer boundary, or clear both in the same draft. Camera/format/orientation changes clear geometry; set up again after relaunch.

Cyan and purple lines show the outer boundary and infield in the browser; the gate is gold. The tracked **car center** must be clearly outside the perimeter or inside the infield for **0.12 seconds** before the iPhone plays a short double buzzer. A small edge uncertainty band suppresses jitter. The box turns red outside; the dashboard shows the incident total. A continuous excursion buzzes once, with **0.25 seconds clearly back inside** required to rearm. Missing tracking is unknown, and cannot finish the outside confirmation interval. Reacquiring an already-counted excursion does not double count it.

**Test buzzer** plays a stronger three-burst 950/1400 Hz alert. Its level is independent of spoken cues: use **Device → Audio & screen → Out-of-bounds alert volume**. Speech pauses while the alert plays, then resumes. The camera iPhone’s media/speaker volume remains the hardware limit. The buzzer has its own on/off toggle, independent of spoken cues. Incidents are still logged when muted. Debug logs include the first outside observation's capture PTS, position, practice/timed phase and timed lap number; this is an observed-outside timestamp, not an interpolated wheel/tape crossing. Reset clears incidents along with lap history, keeping boundary geometry. The live/fullscreen display shows boundary exits for the current lap, and completed-lap results include a **Crossings** column. One confirmed off-track excursion counts once until stable reentry; practice exits remain separate from timed lap 1. Delayed confirmations belong to the lap containing the first outside capture timestamp. The session total includes practice; historical laps without recorded counts show a dash. **No time penalty is applied yet.**

## Debug video and logs

Automatic recording is armed while RC Vision is active. It saves during an explicitly started race session, for 30 seconds after setup/control activity, or after confirmed scene motion, with a 10-second motion tail. Merely viewing the stream or polling status does not prolong recording. Idle motion checks sample a maximum 160-pixel luma image at 5 Hz; they do not acquire a car or announce detection. With a saved outline, only movement inside the allowed track surface triggers idle debug recording; without one, it monitors the whole scene. Session/setup recording remains independent of motion. It saves silent H.264 MOV video (up to 1280-pixel long edge / 15 FPS) from unmodified camera frames, independently of the stream. JSONL logs include capture timestamps, frame-to-host-clock mapping, boxes/confidence, practice/lap state, acquisition/loss events, requested spoken cues, commands and device diagnostics. `videoTimeZeroCapturePTS` maps MOV time zero to the original capture clock. Audio cues are played on the phone; microphone audio is not recorded.

Segments finalize when activity ends, every two minutes, on capture size changes, on **Stop and save recording**, and when the app backgrounds. Camera/mode/orientation changes and every segment boundary are recorded; encoder backpressure drops frames with log entries. Only finalized segments are offered for download. In the browser, open **Recordings** and use **Save segment now** or **Disarm & save**; on iPhone use **Share latest video and logs**, or Files → On My iPhone → RC Vision → DebugSessions. The raw video has no burned-in overlays; matching boxes/times are in the log for replay/debugging.

Files remain local until explicitly shared/downloaded. Download video/logs, then use the browser’s confirmed **Delete** action for a segment or **Delete all saved videos & logs**. Bulk deletion removes saved segments in one snapshot and keeps the active writer; it does not arm or extend recording. Disarm and save first if you also want the current segment included. Recording stops before a new segment if saved debug data reaches 4 GB or free space falls below 512 MB; it does not automatically delete footage. A force-quit/crash can leave the current segment unfinalized; prior finalized segments remain available. This debug recorder does not implement full-resolution M5 recording.

## What works now

- Physical ultra-wide / wide camera selection, live preview and portrait/landscape rotation.
- Device-discovered 720p, 1080p and 4K modes at 15/30/60 FPS where supported. No virtual multi-camera or automatic lens switching.
- Exposure compensation and exposure, focus and white balance locks where supported; off/standard stabilization where supported.
- Independent stream size, frame-rate ceiling and JPEG quality; Core Image uses Metal when available. Idle setup skips car analysis and race-frame logs.
- One JPEG encode per output frame, multiple browser clients, bounded queues and slow-client frame dropping.
- Configurable port, Wi-Fi IPv4 address, URL QR code, Bonjour `_http._tcp` advertisement and Wi-Fi listener restart.
- Native/browser metrics, screen sleep prevention, dim mode, basic thermal reduction (serious: max 1280 / 15 FPS; critical: max 640 / 5 FPS).

The browser provides live preview, fullscreen, snapshot, reconnect, draft course editing/deletion, explicit race controls and recording downloads/deletion. **Device** offers physical lens/mode, view rotation, supported exposure/focus/white-balance locks, stabilization, stream quality, pause/resume capture or streaming, retry camera, app sound volume and dim-screen controls. The HTTP server stays available when capture or streaming is paused. Keep RC Vision open in the foreground; no tripod-phone interaction is needed for these controls. Port changes and initial OS permissions remain native setup. On iPhone browsers without element fullscreen support, Fullscreen expands the viewer to the visible browser viewport, preserving editing controls and an Exit fullscreen button. Rotation and Safari toolbar resizing update the layout; browser chrome may remain visible.

## HTTP interface

| Method / path | M1/M2 behavior |
| --- | --- |
| `GET /` | Self-contained browser viewer |
| `GET /stream` | Multipart MJPEG; each JPEG includes `X-Timestamp` (camera presentation seconds) |
| `GET /snapshot` | Latest **stream-resolution** JPEG; 503 before the first frame |
| `GET /api/health` | Server liveness, independent of camera permission |
| `GET /api/status` | Camera/device state and metrics |
| `GET /api/camera/capabilities` | Physical camera IDs and supported modes |
| `GET /api/camera/settings` | Applied settings; `remoteSettingsWritable: true` |
| `GET /api/recordings` | Debug status and finalized video/log download links |
| `GET /recordings/<name>` | Bounded 64 KiB streaming download of a finalized, allowlisted file |
| `GET /api/tracking` | Tracking box and lap state |
| `POST /api/tracking` | JSON detection, car/line/polygon selection, boundary clearing, buzzer/test, reset, stop and voice controls |
| `POST /api/control` | Validated remote camera, capture, streaming, audio, screen and recording commands |
| `POST /api/camera/settings` | 405; use `/api/control` |

HTTP is restricted to Wi-Fi in the iPhone app, with no router changes. M1/M2 has **no authentication or TLS**: use a trusted private network. PIN/token access is M4. Up to 16 sockets (including ordinary HTTP requests) are allowed; two concurrent streams are covered by automated socket tests. Ten-second request/stalled-send timeouts and an 8 KiB header limit bound resource use. No HTTP/2, chunked request bodies, CORS or keep-alive API connections. Mutation commands accept at most 8 KiB of JSON; content type and browser Origin are validated. Atomic `course` commands include the expected `courseRevision`; stale edits and geometry changes during a session return 409.

The race dashboard polls status every 500 ms and interpolates the on-screen clock between replies; lap timing itself stays on the iPhone capture clock. The viewer retries errors, refreshes after foregrounding, and renews the MJPEG connection every 60 seconds to recover silent stream stalls. The server stays independent of any browser. Offline operation uses no CDN, hosted assets or external JavaScript.

## Build and test

```sh
swift test
xcodebuild -project RCVision.xcodeproj -scheme RCVision \
  -configuration Debug -destination 'generic/platform=iOS' \
  -derivedDataPath DerivedData CODE_SIGNING_ALLOWED=NO build
```

The unsigned build verifies compilation; it cannot be installed on an iPhone until signed with a development team.

For an optional **synthetic** desktop HTTP/viewer smoke test:

```sh
swift run -c release StreamFixture
# Browse http://127.0.0.1:8081/; Ctrl-C stops the test server.
```

This fixture uses a moving synthetic rectangle on a green background, never a camera, and does not measure iPhone capture/encoding performance. Its networking permits loopback for development tests; the shipping iPhone app requires Wi-Fi.

## Troubleshooting

- **No image:** allow Camera access in iPhone Settings and keep RC Vision open. Simulator has no supported rear camera; its error is expected.
- **Browser cannot connect:** allow Local Network access; use the exact HTTP URL, same Wi-Fi and port; disable guest/client isolation on the access point. Check VPN routing if applicable. Tap **Restart server** after changing permissions.
- **Wi-Fi changed:** the URL and QR update to the new IPv4 address. Open the new URL if the network assigned a different address.
- **Port already used:** choose another port between 1024 and 65535 and tap Apply port.
- **Automatic detection is waiting:** save the finish line and press Start session, keep the camera fixed and move the car near that line until a green box appears. Use Manual box to guide acquisition, then move the car.
- **Warm phone / low FPS:** use lower stream resolution, FPS or JPEG quality; avoid direct sunlight; use the dim mode. 4K/60 capture requires separate physical testing.
- **Focus toggle unavailable:** some ultra-wide cameras have fixed focus; the app disables unsupported controls.
- **Signing failed:** add an Apple Account in Xcode, select a Personal Team, use a unique bundle ID, unlock/trust the phone and enable Developer Mode. No paid membership is needed for personal on-device testing.
- **Xcode uses Command Line Tools:** set Xcode → Settings → Locations → Command Line Tools to Xcode 26.6, or run `sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer` in Terminal.

See [future multi-car TODO](RCVision/Documentation/TODO.md), [architecture and plan](RCVision/Documentation/PLAN.md), [physical-device test protocol](RCVision/Documentation/DEVICE_TESTING.md) and [verification results / limitations](RCVision/Documentation/RESULTS.md).

Replay only the measured car centers and acquisition/loss markers from a debug log with `swift run TrackingReplay --observations INPUT.jsonl OUTPUT.json`. This diagnoses timer decisions independently of video re-tracking; supply private logs locally.

Dual-camera capture feasibility has been checked on the paired iPhone. Tracking currently uses one selected lens; calibrated fusion remains unimplemented. See [dual-camera assessment and required integration](RCVision/Documentation/DUAL_CAMERA.md).

## Calibration benchmark

[TrackBenchmark](Tools/TrackBenchmark/README.md) scores original recording frames against separately supplied reference geometry, with occlusion masks, session-separated held-out cases, negative scenes and imported-model proposals. Reports include input/executable fingerprints and comparison galleries. The approved private course is never embedded in the app. See [measured results](RCVision/Documentation/RESULTS.md) and the [open-model review](RCVision/Documentation/VISION_MODELS.md). Start/finish remains manual when no unique supported connector is found; very dark or heavily obscured scenes can correctly fail without changing the saved course.
