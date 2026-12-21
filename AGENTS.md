# RC Vision development guidelines

- Native SwiftUI / AVFoundation iOS app; no cloud or external backend and no third-party packages.
- Select physical rear ultra-wide or wide cameras, never a virtual multi-camera device.
- Camera/session operations run on the camera queue. JPEG work and networking run off the main thread.
- Preserve camera sample presentation timestamps and host monotonic arrival time. Future CV consumes original CVPixelBuffers, never decoded MJPEG.
- Every consumer must bound pending work and drop stale frames. Encode once, fan out immutable JPEG data.
- Check actual device formats and frame-rate ranges; never assume 4K/60 support.
- Keep the Swift package core macOS-testable with `swift test`. Build the iOS target with Xcode when installed.
- M1/M2 and an initial single-car Vision tracker/lap timer are implemented. Recording, full calibration and multi-car identities remain future work. Keep live and recorded replay on the same RaceEngine. Lap timing uses car-center crossings of a finite line and capture PTS; never infer crossings through tracking gaps.
- Record measured results separately from targets; sustained iPhone testing is mandatory before claiming performance.
