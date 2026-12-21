# Verification and limitations

Date: 2026-12-20 (America/Los_Angeles).

## SDK verification

- macOS 26.7.1, Intel x86_64.
- Xcode 26.6, build 17F113; Intel and arm64 executable, code signature verified.
- First-launch status passes. iPhoneOS and iPhoneSimulator SDK 26.5 are available.
- Swift 6.3.3. iOS SDK smoke typecheck imports SwiftUI, AVFoundation, Network, CoreImage, Metal, VideoToolbox, Vision and CoreML successfully for arm64 iOS 16.

## Automated validation

- Generic iOS device Debug build: passed, unsigned.
- Generic iOS Simulator Debug build: passed, unsigned.
- Core suite: 8 tests passed, including real localhost sockets for two MJPEG consumers, disconnect/reconnect, JPEG snapshot, status/capabilities/settings/health JSON, bundled viewer, unsupported POST/unknown routes, invalid port, HTTP parsing, binary multipart framing and bounded mailbox behavior.
- Browser smoke test: embedded viewer rendered synthetic 640×360 MJPEG in the in-app browser; reconnect retained valid decoded image dimensions and diagnostics reported a stream client. Fixture stopped after test. Safari/Chrome/Firefox physical checks remain pending.
- One benign Xcode build warning: App Intents metadata extraction is skipped because the app does not use AppIntents.

## Physical device

- iPhone 12 Pro Max, iOS 27.0.1; Developer Mode enabled and developer disk image services available.
- Selected the signed-in Personal Team and generated an Apple Development signing identity and managed provisioning profile using Xcode.
- Signed Debug device build: passed. Code signature verification: passed.
- Installation of `com.rcvision.camera`: succeeded via `devicectl`.
- Launch on the connected iPhone: succeeded via `devicectl` on 2026-12-20 at 18:20 PST.
- Provisioning profile embedded in this build expires at 2027-12-21 02:20:23 UTC; renewal behavior follows Apple's account/profile policy.
- Camera/Local Network permissions, actual camera stream and sustained performance still require physical verification. Installation and launch do not establish the 30-minute benchmark.

## Single-car tracking / lap-timing verification

- User reported the original live stream working on the iPhone.
- Reviewed local `IMG_5723.MOV`: 26.275 seconds, 1920×1080, approximately 29.97 FPS, 788 HEVC frames. Original media is untouched and excluded from Git, along with local analysis artifacts.
- Replayed all 788 frames through the shared Apple Vision tracker and RaceEngine. Tracking stayed valid for 788/788 frames, minimum confidence approximately 0.63. Sampled stills visually checked the green box against the car around the entire circuit.
- A manually placed line along the cross-track tape produced first start at interpolated capture time approximately 1.710 s (confirmed at 1.800 s), lap 1 ending at 13.937 s for **12.227 s**, and lap 2 ending at 24.298 s for **10.361 s**. These are recording-derived estimates with a manually placed line, not calibrated physical timing measurements.
- Replay processing took approximately 39.7 seconds on this Intel Mac; this does not establish real-time iPhone tracking performance.
- Core suite now passes **18 tests**, including finite-line endpoints, first start, two forward laps, reverse rejection, reset, suspension, bounded history, hysteresis (including a car dwelling near the line), debounce, tracking gaps, fragmented POSTs, JSON validation and Origin rejection, plus the existing HTTP/streaming tests.
- Generic iOS build passes. Browser smoke test confirms line selection reaches the server with normalized coordinates, voice toggles, reset preserves the line and returns to waiting with zero completed laps, and no browser console errors.
- Signed tracking/timing update built, code signature verified, installed and launched successfully on the connected iPhone at 18:55 PST. Process remained running after launch.
- Live on-device car selection, native preview alignment, spoken audio audibility and sustained tracking performance require physical confirmation with the RC car. No annotated video was created; overlays are for live camera/stream only.

## Automatic acquisition / recovery verification

- Acquisition no longer requires a manually selected car box. The user still sets the finish line; initial motion acquisition searches near that gate, then Vision follows the car around the course.
- Clean replay of the same 788-frame recording: first automatic acquisition at **1.567 s**, before the first tape crossing. It starts timing, then records two completed laps: approximately **12.248 s** and **10.353 s**. Sampled stills verified the automatically acquired box follows the actual small car around the circuit.
- Forced frame gap from 9–10 s: box hidden while lost; automatic reacquisition at **10.070 s** near the car's new location on the far side of the track. Two completed laps retained; no manual car box was supplied.
- Forced black analysis frames from 9–10 s, with capture timestamps continuous: low-confidence tracking is hidden; automatic reacquisition at **10.070 s** after the picture returns. Two completed laps retained. Source footage is unchanged.
- The detector rejects stationary parked objects, translation/exposure changes and large scene changes in unit tests. Capture YUV luma and replay BGRA sampling are cross-checked. Automatic wait-for-line, stop and rearm are tested.
- **24 unit/integration tests pass.** JavaScript syntax validation passes. Signed optimized iOS Release build passes with iOS SDK 26.5; no third-party model, library or external service added.
- Clean replay took about 25.1 s on this Intel Mac; the parallel recovery tests took 28.6–31.1 s each. This is not a sustained iPhone throughput benchmark.
- Optimized Release update installed and launched successfully on the connected iPhone at 19:16 PST; the process remained running after launch.
- This is motion/contrast-based single-car acquisition, not trained semantic recognition or multi-car re-identification. The camera must be fixed; move the car to acquire it. Moving people or clutter near the gate, low contrast and occluded crossings remain limitations. Physical automatic tracking/thermal testing is still required on the actual course.

## Known limitations

- M1/M2 prototype: no authentication/TLS, remote settings write, full-resolution snapshot, recording, full calibration, automatic multi-car tracking or drift scoring. No WebRTC/HLS.
- Camera defaults and supported formats must be verified on the actual device. Simulator cannot emulate the physical rear ultra-wide lens.
- The snapshot reuses the stream JPEG to preserve one encode per frame. A separate full-resolution request path is M3.
- The web viewer can configure tracking, finish line, lap reset/stop and voice. Camera settings remain read-only remotely. Native controls configure the camera and stream.
- The app must remain foregrounded; screen lock/background pauses capture and server. Dim mode avoids locking.
- Native camera/stream settings are session-local and reset on relaunch. Wi-Fi IPv4 URL discovery currently uses iPhone interface en0; IPv6-only networks are not covered.
- Listener failures show an error and have a manual Restart server action. Network changes trigger automatic restart; the browser must use the new URL after an IP address change.
- Thermal policy is a safeguard, not a validated sustained performance guarantee. 1080p/30, 4K and 60 FPS have no measured device results yet.
