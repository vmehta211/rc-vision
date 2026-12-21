# RC Vision

A native iPhone camera and local Wi-Fi MJPEG viewer for RC tracks. M1 (camera) and M2 (network streaming) are implemented, with automatic moving-car tracking, an untimed practice lap, spoken lap timing and local debug video/logs. No cloud, paid developer membership, external server, or third-party packages are needed.

Default: physical rear **0.5× ultra-wide**, **1920×1080 at 30 FPS**, JPEG stream up to 1920 pixels on the long edge at 30 FPS, quality 70%, HTTP port **8080**. These are settings and benchmark targets, not measured sustained performance claims.

## Install on your iPhone

1. Open `RCVision.xcodeproj` in Xcode 26.6 or a compatible newer version. This project targets **iOS 16+**. This Intel Mac has Xcode 26.6 and the iOS 26.5 SDK.
2. In **Xcode → Settings → Apple Accounts**, add your free Apple Account.
3. Select the **RCVision** target → **Signing & Capabilities**, enable automatic signing and choose your **Personal Team**. If the bundle ID is unavailable, change `com.rcvision.camera` to a unique identifier.
4. Connect and unlock the iPhone, accept **Trust This Computer**, and enable **Settings → Privacy & Security → Developer Mode** if requested. A restart may be required.
5. Select the physical iPhone as the run destination and press **Run**. Approve any developer certificate trust prompt in iPhone **Settings → General → VPN & Device Management**.
6. Allow **Camera** and **Local Network** access. Connect the browser device to the same Wi-Fi. Open the displayed `http://<iPhone-IP>:8080/` URL or scan its QR code.

A free provisioning profile expires periodically (typically seven days); run from Xcode again to renew it. Once installed, streaming needs only the iPhone and Wi-Fi: disconnect the Mac. Keep the app in the foreground. Screen locking and backgrounding pause camera capture; **Dim screen** keeps the app open with a dark overlay.

## Track a car and time laps

1. Fix the camera in its final position. Choose **Detect blue tape** to suggest the boundaries and the strip cross-cutting the lane as start/finish. Review the cyan boundaries and pink gate, then **Use detected track** to apply them together. **Edit detected start/finish** adjusts its endpoints before activation. If detection is unclear, **Set start/finish** draws an editable gate manually. Manual boxes likewise support corner resizing and moving before applying.
2. Move the car near that line. RC Vision automatically acquires the small moving vehicle and draws a green box in the native preview and MJPEG stream. Start driving toward the gate once the box appears. No car box is required. The line appears yellow.
3. Drive. The first car-center crossing starts an **untimed practice lap**, learning the car’s size and route. The next forward crossing completes practice and starts **timed lap 1**. Following forward crossings finish a timed lap and announce its count and time **from the iPhone speaker**. The dashboard shows completed laps, current time, last lap and best lap.
4. **Reset laps and timer** clears all lap history and waits for the next crossing, preserving the finish line and restarting moving-car acquisition and practice. **Stop tracking** cancels the in-progress lap while retaining completed laps and the line. Voice can be toggled from either interface.

Automatic acquisition uses downsampled motion/contrast proposals and Apple Vision tracking, entirely on-device. The initial search is restricted to the configured start/finish area to avoid unrelated room motion. After acquisition, lost tracking triggers another search around the last position, expanding over time, with a coarse appearance check. The box hides while searching and returns when the car is reacquired. **Auto detect car** restarts acquisition; **Manual box** is an optional fallback, to guide acquisition; the selected car must move.

This is a fixed-camera, single-moving-car detector, not a trained semantic car classifier or multi-car identity system. A stationary car is acquired when it moves; people, another vehicle or moving clutter in the driving area can still confuse it. Parked vehicles are excluded by motion proposals, and existing Vision tracks must keep showing movement and independent motion evidence. A car that stops is released after approximately 0.75 seconds and is reacquired when it moves. Practice learns a bounded size/route prior to narrow later recovery. Crossings during tracking gaps are not inferred, and reacquisition breaks crossing continuity while retaining elapsed lap time. Reset if a crossing was missed.

The lap gate uses the **car center**, a finite line segment, a small hysteresis band, the first crossing's direction and a two-second minimum lap interval. Crossing times are interpolated between capture timestamps. Displayed hundredths are not a claim of 10 ms physical accuracy. Camera movement, occlusion, motion blur, perspective, line placement and frame rate affect results. Rotate the phone or change camera/capture mode only before setting up a race; these changes clear the line and race state. Backgrounding stops tracking and cancels the in-progress lap, retaining completed laps and the line. Automatic search resumes after returning; move the car near the start/finish area.

Annotated streaming is limited to the tracking rate (up to 30 FPS, reduced under thermal pressure) and uses the exact analyzed frame for box alignment. Original capture resolution/FPS stay independently configured. The native preview displays the latest tracking result.

This is one-car tracking, not multi-vehicle identity tracking or full track calibration. Start/finish selection and race history are session-local. Set up again after relaunch.

## Out-of-bounds buzzer

For automatic setup, choose **Detect blue tape** in the native app or browser while the entire course is visible and stationary. It suggests an outer boundary, optional infield, and the unique blue strip joining them across the driving lane as start/finish. Review the cyan preview; use **Edit detected outline/infield** to adjust points, then **Use detected track** to activate both together. **Discard detection** keeps existing boundaries. Failed scans also preserve existing boundaries. The detected start/finish is pink during review and yellow after activation. **Edit detected start/finish** lets you adjust it or supply a manual gate if absent. Applying a proposed gate resets lap history and begins a fresh practice sequence; do this before racing. If there is no clear continuous cross-strip or more than one strong candidate, choose the gate manually. Boundary-only application preserves an existing manually selected gate.

Detection runs only on request, using a maximum 640-pixel color image, local lighting correction, limited gap repair and native Vision contours. It does not run blue-tape segmentation on every racing frame. Large gaps, clipped courses, shadows, blue furniture and parked vehicles hiding tape can cause missing/irregular outlines; review those areas before applying. Broad off-center or unusual infield shapes may need manual adjustment. The proposed polygons and one-shot processing time are included in debug logs. Do this setup before driving timed laps.

For manual setup, choose **Track outline** in the native app or browser. Tap 3–32 points around the outer course in order; the outline can be concave. Drag vertices or the center handle to adjust, use **Undo point** to remove the last vertex, then **Apply selection**. For a loop, use **Infield area** to mark the inner no-drive region the same way. The current version supports one editable infield polygon. Crossed or degenerate outlines cannot be applied. Clear either the infield or all boundaries as needed. Camera/format/orientation changes clear geometry; set up again after relaunch.

Orange lines show the boundaries. The tracked **car center** must be clearly outside the perimeter or inside the infield for **0.12 seconds** before the iPhone plays a short double buzzer. A small edge uncertainty band suppresses jitter. The box turns red outside; the dashboard shows the incident total. A continuous excursion buzzes once, with **0.25 seconds clearly back inside** required to rearm. Missing tracking is unknown, and cannot finish the outside confirmation interval. Reacquiring an already-counted excursion does not double count it.

**Test buzzer** checks the phone sound at your current volume. The buzzer has its own on/off toggle, independent of spoken cues. Incidents are still logged when muted. Debug logs include the first outside observation's capture PTS, position, practice/timed phase and timed lap number; this is an observed-outside timestamp, not an interpolated wheel/tape crossing. Reset clears incidents along with lap history, keeping boundary geometry. **No time penalty is applied yet.**

## Debug video and logs

Recording starts automatically while RC Vision is active. It saves silent H.264 MOV video (up to 1280-pixel long edge / 15 FPS) from unmodified camera frames, independently of the stream. JSONL logs include capture timestamps, frame-to-host-clock mapping, boxes/confidence, practice/lap state, acquisition/loss events, requested spoken cues, commands and device diagnostics. `videoTimeZeroCapturePTS` maps MOV time zero to the original capture clock. Audio cues are played on the phone; microphone audio is not recorded.

Segments finalize every two minutes, on capture size changes, on **Stop and save recording**, and when the app backgrounds. Camera/mode/orientation changes and every segment boundary are recorded; encoder backpressure drops frames with log entries. Only finalized segments are offered for download. In the browser, open **Debug recordings**; on iPhone use **Share latest video and logs**, or Files → On My iPhone → RC Vision → DebugSessions. The raw video has no burned-in overlays; matching boxes/times are in the log for replay/debugging.

Files remain local until explicitly shared/downloaded. Export then remove them in Files when no longer needed. Recording stops before a new segment if saved debug data reaches 4 GB or free space falls below 512 MB; it does not automatically delete footage. A force-quit/crash can leave the current segment unfinalized; prior finalized segments remain available. This debug recorder does not implement full-resolution M5 recording.

## What works now

- Physical ultra-wide / wide camera selection, live preview and portrait/landscape rotation.
- Device-discovered 720p, 1080p and 4K modes at 15/30/60 FPS where supported. No virtual multi-camera or automatic lens switching.
- Exposure compensation and exposure, focus and white balance locks where supported; off/standard stabilization where supported.
- Independent stream size, frame-rate ceiling and JPEG quality; Core Image uses Metal when available.
- One JPEG encode per output frame, multiple browser clients, bounded queues and slow-client frame dropping.
- Configurable port, Wi-Fi IPv4 address, URL QR code, Bonjour `_http._tcp` advertisement and Wi-Fi listener restart.
- Native/browser metrics, screen sleep prevention, dim mode, basic thermal reduction (serious: max 1280 / 15 FPS; critical: max 640 / 5 FPS).

The browser has live preview, fullscreen when available, snapshot, reconnect, diagnostics, one-shot blue-tape detection/review, car/line selection, lap timing, reset and iPhone voice controls. Camera and stream settings are changed **on the iPhone** in M1/M2. Apply stream settings and port changes with their respective buttons.

## HTTP interface

| Method / path | M1/M2 behavior |
| --- | --- |
| `GET /` | Self-contained browser viewer |
| `GET /stream` | Multipart MJPEG; each JPEG includes `X-Timestamp` (camera presentation seconds) |
| `GET /snapshot` | Latest **stream-resolution** JPEG; 503 before the first frame |
| `GET /api/health` | Server liveness, independent of camera permission |
| `GET /api/status` | Camera/device state and metrics |
| `GET /api/camera/capabilities` | Physical camera IDs and supported modes |
| `GET /api/camera/settings` | Applied settings; `remoteSettingsWritable: false` |
| `GET /api/recordings` | Debug status and finalized video/log download links |
| `GET /recordings/<name>` | Bounded 64 KiB streaming download of a finalized, allowlisted file |
| `GET /api/tracking` | Tracking box and lap state |
| `POST /api/tracking` | JSON detection, car/line/polygon selection, boundary clearing, buzzer/test, reset, stop and voice controls |
| `POST /api/camera/settings` | 405; remote configuration is M3 |

HTTP is restricted to Wi-Fi in the iPhone app, with no router changes. M1/M2 has **no authentication or TLS**: use a trusted private network. PIN/token access is M4. Up to 16 sockets (including ordinary HTTP requests) are allowed; two concurrent streams are covered by automated socket tests. Ten-second request/stalled-send timeouts and an 8 KiB header limit bound resource use. No HTTP/2, chunked request bodies, CORS or keep-alive API connections. Tracking commands accept at most 2 KiB of JSON; content type and browser Origin are validated. Camera settings remain read-only remotely.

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
- **Automatic detection is waiting:** set the finish line first, keep the camera fixed and move the car near that line until a green box appears. Use Manual box to guide acquisition, then move the car.
- **Warm phone / low FPS:** use lower stream resolution, FPS or JPEG quality; avoid direct sunlight; use the dim mode. 4K/60 capture requires separate physical testing.
- **Focus toggle unavailable:** some ultra-wide cameras have fixed focus; the app disables unsupported controls.
- **Signing failed:** add an Apple Account in Xcode, select a Personal Team, use a unique bundle ID, unlock/trust the phone and enable Developer Mode. No paid membership is needed for personal on-device testing.
- **Xcode uses Command Line Tools:** set Xcode → Settings → Locations → Command Line Tools to Xcode 26.6, or run `sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer` in Terminal.

See [architecture and plan](RCVision/Documentation/PLAN.md), [physical-device test protocol](RCVision/Documentation/DEVICE_TESTING.md) and [verification results / limitations](RCVision/Documentation/RESULTS.md).
