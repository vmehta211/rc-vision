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

## Known limitations

- M1/M2 prototype: no authentication/TLS, remote settings write, full-resolution snapshot, recording, calibration, tracking, lap timing or drift scoring. No WebRTC/HLS.
- Camera defaults and supported formats must be verified on the actual device. Simulator cannot emulate the physical rear ultra-wide lens.
- The snapshot reuses the stream JPEG to preserve one encode per frame. A separate full-resolution request path is M3.
- The web viewer is read-only except local fullscreen/reconnect/snapshot actions. Native controls configure the camera and stream.
- The app must remain foregrounded; screen lock/background pauses capture and server. Dim mode avoids locking.
- Native camera/stream settings are session-local and reset on relaunch. Wi-Fi IPv4 URL discovery currently uses iPhone interface en0; IPv6-only networks are not covered.
- Listener failures show an error and have a manual Restart server action. Network changes trigger automatic restart; the browser must use the new URL after an IP address change.
- Thermal policy is a safeguard, not a validated sustained performance guarantee. 1080p/30, 4K and 60 FPS have no measured device results yet.
