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

## Single-car tracking and spoken laps

- Mount the camera, select a tight box around a stationary car in the native app and separately in the browser; verify green-box alignment in portrait/landscape and with different stream sizes.
- Draw the start/finish line on the actual cross-track tape. Confirm first crossing starts untimed practice, second starts timed lap 1 with count zero, then later complete circuits produce counts 1 and 2 with spoken lap times.
- Reset mid-lap: count/history/time should clear, line remains, moving-car search restarts, and a new practice circuit is required. Stop tracking and background the app: completed history should remain, in-progress lap should cancel, and moving-car reacquisition should be automatic after rearming.
- Check spoken output with phone volume raised, voice enabled/disabled and any Bluetooth audio routing in use. Confirm the browser voice toggle controls the phone speaker.
- Wiggle near the line, cross outside an endpoint and reverse across it: no duplicate completed laps. Test occlusion; the box must hide and no unseen crossing should be synthesized.
- Change camera/capture format or rotate after calibration: the line/race should clear. Verify reselecting a lost car breaks crossing continuity; reset if a crossing was missed.
- Observe tracking FPS/processing milliseconds and thermal state during a sustained run. Compare automatic crossing times against visual frame review before treating lap times as measured performance.

## Automatic acquisition / recovery

- Mount the camera, set the start/finish tape line, and move the car near it. Verify a green box appears without drawing a car box, before the first timed crossing.
- Stop the car and resume; the known-car box should survive a short stop (up to 10 seconds while the visual match remains valid), then release after the bounded grace period and return on movement. Briefly obscure the car, then drive away from the occluder: the box should hide and automatically return without manual selection.
- Verify automatic recovery around the full track, not only near the initial gate. Confirm elapsed lap time continues, but no crossing is invented across an unseen interval.
- Stop tracking, then use Auto detect or set a new line; acquisition should rearm. Background/foreground the app and verify automatic search resumes.
- Check parked vehicles, reflections and small camera vibration do not steal the initial target. Keep people and other moving objects out of the driving area; multiple moving cars are not supported identity tracking.
- Observe tracking FPS/CPU/thermal behavior using the optimized Release build. Use Manual box to guide motion acquisition for a low-contrast vehicle; it must still move.

## Editable selections, audio and debug files

- In both native preview and browser, draw a rough car box, resize all four corners, move with its center/interior, then Apply. Edit an existing line by moving either endpoint and its center. Cancel must preserve the active geometry/race. Check letterboxing and rotation; geometry is invalidated on camera orientation changes.
- Leave another RC truck parked in view. Drive only the intended car, stop it, resume and obscure it. Verify only moving acquisition, stationary release, automatic recovery and debounced acquisition/loss cues. Moving people/another active car remain outside the supported scope.
- Check practice start/completion, timed lap start/count/time/new-best, reset, stop and voice mute audibility. Confirm first practice circuit never increments timed completed laps. Raise phone volume as appropriate.
- Record at least two minutes; verify completed MOV/JSONL pairs appear in browser downloads and Files. Stop recording to finalize immediately; share the latest pair natively. Background/foreground and change camera mode; verify each saved segment plays.
- Compare MOV relative time with JSONL capture PTS using `videoTimeZeroCapturePTS`. Review box/confidence, loss/acquisition, race state, commands, requested cue and thermal logs against the raw frames. Confirm microphone audio is absent and video has no overlays.
- Test low-storage/failure handling without filling a personal phone; export/remove only app debug files explicitly selected in Files. Observe memory/CPU/thermal during a full moving-car session. Brief idle-camera checks do not replace the sustained benchmark.

## Out-of-bounds alerts

- On the fixed camera view, mark an outer outline and optional infield using 3–32 ordered points. Move a vertex and center, undo a point, cancel and re-open to verify edits are only committed by Apply. Try a crossed polygon; Apply must remain unavailable or the API must reject it. Verify native/browser alignment after stream resizing.
- Tap Test buzzer on the phone and browser. Check volume and the actual audio route. Buzzer mute is independent of spoken race cues. Verify a test does not increment incidents.
- Drive outside the outer perimeter and cut through the infield. Expect a double buzz once after sustained outside observation, a red box and one logged incident. Stay outside: no repeated buzz. Return clearly inside for 0.25 seconds, then exit again: a second incident.
- Wiggle at the tape: edge uncertainty and 0.12-second dwell should suppress jitter. Detection uses car center, so merely putting a wheel over the tape does not necessarily trigger it. Brief departures under the dwell threshold are intentionally ignored.
- Lose/reacquire tracking during an excursion. Unknown frames must not complete dwell, and an already-counted excursion must not be counted again until confirmed return inside. Check reset preserves boundaries and clears counts; rotation clears boundaries.
- Verify practice incidents have phase practice with no timed lap number, and timed incidents identify the proper lap. Download logs and verify `outOfBounds` records carry capture PTS/point/phase/lap plus `penaltyApplied: false`. Completed lap times and best time must remain unchanged by alerts.

## Automatic blue tape

- Before driving, mount the phone with the entire course visible. Tap Detect blue tape in native and browser interfaces. Verify cyan outer/infield previews and spoken result; orange active boundaries must remain unchanged until Use detected track.
- Edit detected vertices/center and Apply selection to save the draft. Discard must preserve the active course. Use detected track must apply both outer and infield together without changing lap timing. Verify the detected cross-strip gate too; use the manual fallback if absent or ambiguous.
- Inspect irregular points around parked trucks, the blue basket/furniture, shadows and hidden tape. Edit these areas before activating. Move occluders when practical and re-detect; do not accept an inferred large hidden track section.
- Test no tape, solid blue objects, clipped/open course outlines and warm lighting. Failure must give actionable feedback, preserve current boundaries and leave manual setup available. One closed outline may legitimately produce no infield; add one through Edit detected infield if needed.
- Rotate/change capture mode after detection: proposals must clear. Move the phone only before calibration; translation without orientation change is not automatically detected.
- Check debug `blueTapeDetection` and `raceFrame.tape`: proposed polygons, source capture PTS/dimensions, processingMS and bounded repair reach. Verify no repeated scan during normal racing, then drive two legal laps and intentional departures to check false/missed alerts.

## Cross-strip gate

- Detect blue tape with the cross-cutting strip fully visible. Verify the pink proposed gate follows the actual strip, not a border ribbon. Use detected track should activate it in yellow and reset to waiting for a new practice circuit. First crossing begins practice, the next starts timed lap 1, then completed timed laps are announced.
- Before activation, use Edit detected start/finish, drag either endpoint or its center, and Apply selection. This must change only the proposal. Discard preserves the active race; Use detected track applies the final gate/course together. Verify both browser and native editing.
- Hide/break the cross-strip, show only borders, or add a competing strip. There should be no automatic unique gate when evidence is insufficient/ambiguous. Manual selection remains available, and boundary-only application should retain an existing manual gate.
- Compare frame-level capture timestamps with the detected gate overlay. Auto placement can differ from an earlier manually placed gate, so recorded durations need not match to the hundredth. Review the line before use; no physical timing accuracy claim follows from displayed precision.

- Save the full outer boundary and infield, then move feet outside the course and move an object inside the infield: neither should acquire a car or activate idle recording. Verify allowed-lane motion still acquires, and a known car crossing the boundary still buzzes. Check the shaded web mask against the physical lane.
- Compare the new Test alert at a safe speaker volume, lower the spoken-cue slider while retaining full alert level, and confirm a lap announcement pauses/resumes around the three alert bursts. Physical loudness remains a user/device check.
