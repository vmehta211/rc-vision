# RC Vision development guidelines

- Native SwiftUI / AVFoundation iOS app; no cloud or external backend and no third-party packages.
- Select physical rear ultra-wide or wide cameras, never a virtual multi-camera device.
- Camera/session operations run on the camera queue. JPEG work and networking run off the main thread.
- Preserve camera sample presentation timestamps and host monotonic arrival time. Future CV consumes original CVPixelBuffers, never decoded MJPEG.
- Every consumer must bound pending work and drop stale frames. Encode once, fan out immutable JPEG data.
- Check actual device formats and frame-rate ranges; never assume 4K/60 support.
- Keep the Swift package core macOS-testable with `swift test`. Build the iOS target with Xcode when installed.
- M1/M2 and an automatic single-car motion/Vision tracker/lap timer are implemented. Local debug recording and editable selections are implemented. Full calibration and multi-car identities remain future work. Keep live and recorded replay on the same RaceEngine. Lap timing uses car-center crossings of a finite line and capture PTS; never infer crossings through tracking gaps.
- Record measured results separately from targets; sustained iPhone testing is mandatory before claiming performance.

- Automatic acquisition uses the finish-line area first; recovery uses the last car position/appearance. Treat this as motion-based single-car detection, not a trained semantic classifier. Mark acquisitions and break lap continuity across loss. Require ongoing motion evidence and travel; high Vision confidence is insufficient for a parked vehicle. The first complete circuit is untimed practice, learning size and a bounded route prior before timed laps. Keep recordings and logs bounded independently from capture/tracking; preserve capture PTS and video-zero mapping. Keep the luma history bounded; deploy optimized device builds for CV performance.

- Out-of-bounds uses tracked car center, a validated simple outer polygon and optional infield. Debounce observed outside/inside states, bound incident history, preserve the excursion latch across lost tracking, and never infer missing crossings. Buzzer state is independent of spoken audio. Log phase/lap/capture PTS but do not apply time penalties until explicitly requested.

- Blue-tape detection is one-shot calibration from original color buffers, bounded to a 640-pixel image. Stage validated polygons separately and require explicit Use detected track; failure/discard must preserve active boundaries. The user identifies the cross-track strip as start/finish: propose a unique supported bridge between outer and inner borders, stage its editable gate with the boundaries, and keep a manual fallback for absent/ambiguous strips. Invalidate stale views and never claim color/contour proposals reconstruct large hidden sections. Do not continuously re-run calibration during racing.
