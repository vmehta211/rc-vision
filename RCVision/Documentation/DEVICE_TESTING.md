# Physical-device acceptance protocol

Do not mark the release accepted until the following has been run on the actual iPhone 12 Pro Max. A generic iOS build and localhost tests cannot validate camera behavior, thermal load or Wi-Fi performance.

## Setup and camera (M1)

- Free Personal Team signing; install, unplug Mac, launch independently. Record iOS version, app commit and battery/charging state.
- Allow camera/local-network permissions. Deny each permission once, verify a useful error and recovery after granting permission in Settings.
- Verify the selected physical 0.5× ultra-wide lens by field of view and by covering that lens. Switch to 1×; confirm the physical wide lens is used.
- Verify default 1080p/30. Test every listed mode; unsupported modes must not appear. Test 4K and 60 FPS separately.
- Rotate portrait and both landscape directions. Preview and remote video should match orientation, with no lens switching.
- Adjust exposure and lock it, lock/unlock white balance and focus where supported. Confirm disabled fixed-focus controls. Check stabilization off/standard.
- Background, lock/unlock and return to app; verify camera resumes. Test a camera interruption from another app and media service reset where practical.

## Streaming (M2)

- Same Wi-Fi, no internet: open URL on a second device. Try Safari, Chrome and Firefox; record browser/OS versions. Scan QR code and check the advertised Bonjour service where available.
- Open two browser streams simultaneously; verify both update and client count returns to baseline after closing them.
- Change streaming size/FPS/quality independently from capture. Confirm changing stream size does not change capture format.
- Open snapshot and verify it is a valid current-stream JPEG. M1/M2 does not promise original-resolution snapshots.
- Disconnect/reconnect browser, suspend/resume browser and simulate a stalled stream. Verify recovery, including periodic stream renewal.
- Toggle Wi-Fi off/on and rejoin; verify app URL updates and listener recovers. Reopen the new URL if IP changes.
- Change server port and verify the new URL/QR; test an occupied port and Restart server.

## Sustained benchmark (not yet measured)

Run 30 minutes at 1920×1080 capture / 30 FPS and 1920-pixel stream / 30 FPS / JPEG 70%, with two browser clients. Mount the iPhone as intended above the track. Keep room temperature, charging state and Wi-Fi conditions in the report.

At 0, 5, 10, 20 and 30 minutes record `/api/status`: capture FPS, encoded FPS, processing and encoding milliseconds, frame age, dropped/skipped frames, clients, bytes/sec, resident memory, CPU, battery and thermal state. Save results to a local JSON/CSV file. Observe visible latency with a moving subject; the present timestamp header is not a synchronized end-to-end latency measurement.

Expected: UI stays responsive; no queue growth or monotonic memory increase after warm-up; two streams remain live; thermal throttling is visible in effective stream settings. CPU percentage is process CPU with 100% representing one fully used core, so it can exceed 100%. Dropped/skipped includes intentional replacement when capture exceeds stream FPS and is not solely an error count.

Repeat shorter exploratory runs with 4K capture and 60 FPS where offered. Record sustainable results instead of claiming targets. Do not deliberately overheat the phone. Authentication and a broader reliability stress suite belong to M4.
