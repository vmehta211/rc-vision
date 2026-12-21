# RC Vision

A native iPhone camera and local Wi-Fi MJPEG viewer for RC tracks. M1 (camera) and M2 (network streaming) are implemented. No cloud, paid developer membership, external server, or third-party packages are needed.

Default: physical rear **0.5× ultra-wide**, **1920×1080 at 30 FPS**, JPEG stream up to 1920 pixels on the long edge at 30 FPS, quality 70%, HTTP port **8080**. These are settings and benchmark targets, not measured sustained performance claims.

## Install on your iPhone

1. Open `RCVision.xcodeproj` in Xcode 26.6 or a compatible newer version. This project targets **iOS 16+**. This Intel Mac has Xcode 26.6 and the iOS 26.5 SDK.
2. In **Xcode → Settings → Apple Accounts**, add your free Apple Account.
3. Select the **RCVision** target → **Signing & Capabilities**, enable automatic signing and choose your **Personal Team**. If the bundle ID is unavailable, change `com.rcvision.camera` to a unique identifier.
4. Connect and unlock the iPhone, accept **Trust This Computer**, and enable **Settings → Privacy & Security → Developer Mode** if requested. A restart may be required.
5. Select the physical iPhone as the run destination and press **Run**. Approve any developer certificate trust prompt in iPhone **Settings → General → VPN & Device Management**.
6. Allow **Camera** and **Local Network** access. Connect the browser device to the same Wi-Fi. Open the displayed `http://<iPhone-IP>:8080/` URL or scan its QR code.

A free provisioning profile expires periodically (typically seven days); run from Xcode again to renew it. Once installed, streaming needs only the iPhone and Wi-Fi: disconnect the Mac. Keep the app in the foreground. Screen locking and backgrounding pause camera capture; **Dim screen** keeps the app open with a dark overlay.

## What works now

- Physical ultra-wide / wide camera selection, live preview and portrait/landscape rotation.
- Device-discovered 720p, 1080p and 4K modes at 15/30/60 FPS where supported. No virtual multi-camera or automatic lens switching.
- Exposure compensation and exposure, focus and white balance locks where supported; off/standard stabilization where supported.
- Independent stream size, frame-rate ceiling and JPEG quality; Core Image uses Metal when available.
- One JPEG encode per output frame, multiple browser clients, bounded queues and slow-client frame dropping.
- Configurable port, Wi-Fi IPv4 address, URL QR code, Bonjour `_http._tcp` advertisement and Wi-Fi listener restart.
- Native/browser metrics, screen sleep prevention, dim mode, basic thermal reduction (serious: max 1280 / 15 FPS; critical: max 640 / 5 FPS).

The browser has live preview, fullscreen when available, snapshot, reconnect and diagnostics. Camera and stream settings are changed **on the iPhone** in M1/M2. Apply stream settings and port changes with their respective buttons.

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
| `POST /api/camera/settings` | 405; remote configuration is M3 |

HTTP is restricted to Wi-Fi in the iPhone app, with no router changes. M1/M2 has **no authentication or TLS**: use a trusted private network. PIN/token access is M4. Up to 16 sockets (including ordinary HTTP requests) are allowed; two concurrent streams are covered by automated socket tests. Ten-second request/stalled-send timeouts and an 8 KiB header limit bound resource use. No HTTP/2, request bodies, CORS or keep-alive API connections.

The viewer retries errors, refreshes after foregrounding, and renews the MJPEG connection every 60 seconds to recover silent stream stalls. The server stays independent of any browser. Offline operation uses no CDN, hosted assets or external JavaScript.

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
swift run StreamFixture
# Browse http://127.0.0.1:8081/; Ctrl-C stops the test server.
```

This fixture uses changing green frames, never a camera, and does not measure iPhone capture/encoding performance. Its networking permits loopback for development tests; the shipping iPhone app requires Wi-Fi.

## Troubleshooting

- **No image:** allow Camera access in iPhone Settings and keep RC Vision open. Simulator has no supported rear camera; its error is expected.
- **Browser cannot connect:** allow Local Network access; use the exact HTTP URL, same Wi-Fi and port; disable guest/client isolation on the access point. Check VPN routing if applicable. Tap **Restart server** after changing permissions.
- **Wi-Fi changed:** the URL and QR update to the new IPv4 address. Open the new URL if the network assigned a different address.
- **Port already used:** choose another port between 1024 and 65535 and tap Apply port.
- **Warm phone / low FPS:** use lower stream resolution, FPS or JPEG quality; avoid direct sunlight; use the dim mode. 4K/60 capture requires separate physical testing.
- **Focus toggle unavailable:** some ultra-wide cameras have fixed focus; the app disables unsupported controls.
- **Signing failed:** add an Apple Account in Xcode, select a Personal Team, use a unique bundle ID, unlock/trust the phone and enable Developer Mode. No paid membership is needed for personal on-device testing.
- **Xcode uses Command Line Tools:** set Xcode → Settings → Locations → Command Line Tools to Xcode 26.6, or run `sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer` in Terminal.

See [architecture and plan](RCVision/Documentation/PLAN.md), [physical-device test protocol](RCVision/Documentation/DEVICE_TESTING.md) and [verification results / limitations](RCVision/Documentation/RESULTS.md).
