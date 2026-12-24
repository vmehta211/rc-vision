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

## Editable selections, practice and moving-only tracking

- **28 tests pass**, including manual selection requiring movement, automatic acquisition followed by stationary release, the default full untimed practice circuit, reset, finalized MOV/JSONL export with video clock mapping, multi-chunk HTTP downloads and unknown/path-like filename rejection.
- Browser UI smoke test on the synthetic source: drafted a line, moved an endpoint, applied it; entered car selection, resized a corner after selection, then canceled. Draft handles remained visible and active geometry changed only on Apply.
- Clean 788-frame source replay: acquisition at **1.567 s**, practice confirmed at **1.800 s**, timed lap 1 start confirmed at **14.005 s**, and one completed timed lap of **10.353 s** ending at capture PTS **24.2895 s**. The first full circuit is excluded from timed counts as requested.
- Forced black analysis frames from 9–10 s: loss at **9.003 s**, automatic recovery at **10.070 s**, practice retained, then one timed lap of **10.345 s**. No manual car box and no fabricated crossing across the loss. Both tests released the stopped car near the end of the clip. Source footage remains untouched and uncommitted.
- Parallel replays plus a browser fixture took approximately 42.6–45.9 s each on this Intel Mac; these are correctness checks under contention, not an iPhone throughput claim.
- Signed optimized build and signature verification pass. Initial update installed and launched at **19:47 PST** using a paired **localNetwork / TCP** CoreDevice transport.
- Live HTTP status after launch: camera running, debug recording active, approximately **30.4 capture / 15.2 stream / 15.2 tracking FPS**, **79.3 MB** resident memory and **33.6%** process CPU. The phone was already at **serious thermal pressure**, so throttling was active. Tracking was waiting for a new line; this is a short capture/recording check, not a moving-car or sustained benchmark.
- On-device automatic two-minute segment finalized and both files downloaded over Wi-Fi: **120.040 s**, **1280×720 H.264**, **1,800 frames**, **60,370,789 bytes**. The **972,543-byte JSONL** contains **3,727 records**, including 1,800 strictly increasing video capture timestamps matching the MOV frame count and a capture-PTS/video-zero mapping. This was an idle-camera recording with tracking waiting for a line. A final build with recording failure handling refinements was installed and launched over the local network at **19:50 PST**.
- Real-course audio, native handle ergonomics and discrimination around the parked truck still require physical user testing. Motion-based priors cannot guarantee semantic identity if multiple objects move.

## Out-of-bounds buzzer verification

- **32 tests pass**, including concave containment, self-intersection/degenerate/out-of-range polygons, outside confirmation, one incident per excursion, stable reentry, infield cuts, edge jitter, tracking gaps/reacquisition, practice phase attribution and bounded incident history.
- Replayed 788 source frames with a deliberately tight test perimeter excluding the left part of the course. It emitted exactly two observed-outside incidents: **2.4683 s during practice**, then **14.3050 s on timed lap 1**. These are test-boundary incidents, not claims that the user crossed the physical tape.
- Timed result remains **10.352985543157148 s**, ending at **24.289515133842755 s**: completed-lap JSON exactly matches the same replay with no boundaries. No time penalties are applied. Replay under parallel fixture load took about **38.9 s** on the Intel Mac.
- Browser fixture checks: tapped four outline vertices, dragged a vertex after drawing, applied the polygon, and confirmed boundary status. The separate buzzer toggle changed to off while voice remained on. Infield draft/cancel preserves existing configuration.
- Clean optimized iOS build and strict code-signature verification pass. Installed and launched on the iPhone over paired local-network transport at **20:00 PST**. Live HTTP exposes boundary state and accepts **Test buzzer** with 202; camera and debug recording remain active. Test requests do not count as excursions.
- On-device audio audibility, native polygon handle ergonomics and false alerts near actual track tape require physical testing on the course. This feature detects observed center excursions with a short dwell, not exact wheel/tape crossings.

## Automatic blue-tape calibration verification

- **36 tests pass**, including connected outer/infield tape, single outlines, absent/solid blue, warm lighting and a short gap, rejecting a large open perimeter instead of mistaking infield for outer course, one-shot behavior, staged edits, explicit apply, failure/discard preserving active boundaries and geometry invalidation.
- Detected a **29-vertex outer** and **22-vertex infield** from the first frame of the original course recording. Maximum repair reach for the selected proposal was **6 pixels** in a 640×360 calibration image. The still preview was visually inspected; contours follow the main tape with irregular details at parked vehicles requiring review.
- Replayed all **788 source frames** using those suggested boundaries and the existing finish line: **zero observed-outside incidents**, practice followed by one timed lap of **10.352985543157148 s**, exactly matching completed-lap JSON from the same video without boundary checks. This validates this clip, not arbitrary courses or intentional departures.
- Browser synthetic blue-course smoke test: Detect produced two cyan proposal polygons while active boundaries remained unset. Edited a detected vertex, saved the draft, then Use detected track applied it and updated boundary state. Native/browser JavaScript syntax, clean optimized iOS build and strict signature verification pass.
- Installed/launched over Wi-Fi at **20:23 PST**. On the actual iPhone live view, an explicit scan produced a **28-vertex outer** and **30-vertex infield** in **186.54 ms**; snapshot visually checked. Active boundaries remained unchanged, leaving the cyan proposal for user review. This is one observed calibration duration, not a sustained performance benchmark. Camera capture and local debug recording remain active.
- Live preview still has an outward detail near the blue basket and small details around parked trucks. The detector proposes color/contour geometry, not semantic track reconstruction. Review/edit such points before applying. Start/finish remains separate, and there are still no time penalties.

## Cross-track start/finish verification

- **40 tests pass**, including horizontal/diagonal bridge detection with pixel aspect ratio, rejection of borders/floating marks/broken strips, ambiguity from two cross-strips, staged gate editing and combined application without prematurely starting a timer. Existing capture-clock lap, moving-car, bounds, recording and HTTP tests still pass.
- From the course recording, the proposed gate connects normalized points approximately **(0.29058, 0.18664)** and **(0.37801, 0.23727)**. Pink overlay visually checked against the visible cross-strip.
- Replay of all **788 frames**, using only the detected gate and detected boundaries, yields practice confirmation at **1.8667 s**, timed start confirmation at **14.0050 s**, and one timed lap of **10.37486 s**, ending at interpolated capture PTS **24.34840 s**. There are **zero observed-outside incidents**. The small difference from earlier timing reflects automatic gate placement, not a penalty.
- Clean optimized iOS build, strict signature check and Wi-Fi install/launch pass at **20:35 PST**. The actual live iPhone scan found gate endpoints approximately **(0.30691, 0.08996)** to **(0.38368, 0.13423)** in **182.52 ms** including course calibration. The live snapshot's pink gate was visually checked; it remains a proposal awaiting Use detected track. The current view differs from the earlier recording, hence different normalized coordinates.
- Browser fixture check exercised the missing-infield/manual-gate fallback caused by a moving object obscuring a border: drew/adjusted a proposed gate, saved it without activating timing, then applied the combined setup and confirmed the waiting-for-practice state. Direct mDNS browser navigation was unavailable in the in-app browser; actual-phone requests and snapshots were verified through the LAN API.
- These are one-shot calibration and replay checks. Real-course timing accuracy, audible cues and native handle ergonomics still require physical testing. No time penalties are applied.

## Remote workflow, automatic recording and countdown verification

- **52 tests pass**: session-gated setup, atomic course replacement/deletion, stale revision rejection, remote command validation, debounced cues, practice pass-through, stationary approach, countdown/Go/forward launch, movement/loss/gap cancellation, known-car stationary hold, idle recording, motion confirmation/tail and safe bulk deletion. Legacy capture-clock timing and moving-only acquisition checks still pass.
- A GPT-6.3 architecture review identified and led to fixes for manual-box editing, scan/editor conflicts, stale frozen views, stabilization invalidation, idle frame/log overhead and commands suppressing in-flight crossing events. Commands now serialize behind completed frame processing.
- Browser fixture checks covered deleting a detected gate, deleting a selected boundary vertex, undo, atomic save, explicit Start/Stop, active-session manual car-box adjustment and bulk-delete confirmation/cancellation. Only disposable test fixtures were deleted in automated tests; actual phone footage was preserved.
- Clean optimized iOS build, subsequent final build and strict signature verification pass. Version **0.7.0 (7)** installed/launched on the iPhone over the paired local network at approximately **22:26 PST, December 20, 2026**. HTTP remained reachable during camera/stream pause, and paused capture rejects Start/Detect rather than leaving a stuck scan.
- On the actual static tripod view, recording changed from active to **Armed — waiting for activity or motion** after the initial activity window. Further GET polling did not reactivate it; car analysis was **0 FPS** throughout quiet setup. This is an observed idle-state check, not a battery or sustained racing benchmark.
- The supplied 788-frame two-lap recording now remains in practice with **zero timed laps**: the car never stops for the new countdown. Deterministic tests cover the complete stop/countdown/start sequence; the physical stopped-car countdown and tone audibility require a driving check on the course.
- The final live scan produced 26-point outer/infield polygons and a cross-track gate; the browser draft was visually inspected and left unsaved for user review. An earlier scan omitted an ambiguous gate, so manual correction remains necessary around parked objects. Calibration stays a proposal until Save track; timing stays stopped until Start session.

## iPhone browser fullscreen compatibility

- Replaced the unconditional element `requestFullscreen()` call with feature detection and a viewport-filling fallback when the API is absent or rejects the request. The fallback retains controls/editing, updates on visual-viewport resize/rotation, restores scroll/background access on exit, and supports Escape.
- JavaScript syntax and isolated checks pass for missing API, rejected native request, native entry/exit, viewport resize and scroll restoration. Browser fallback entry/exit was visually checked at desktop, 390×720 portrait and 720×390 landscape sizes. These browser checks do not emulate Safari’s own toolbar behavior on a physical client iPhone.
- Version **0.7.1 (8)** contains the fix. Safari’s own browser chrome can remain visible; the page cannot force it away when native fullscreen is unavailable.

## Fullscreen race controls and Home Screen guide

- Fullscreen displays the shared camera-clock timer, completed lap count and race phase, with Start/Stop and an explicit stop-and-reset confirmation. Browser fixture checks exercised each action without leaving fullscreen, plus portrait 390×720 and landscape 720×390 layouts. Saved recordings are unaffected by reset.
- Install opens an accessible, scrollable in-app Safari Home Screen guide with the current viewer address. Local manifest, standalone metadata and the existing app icon support the shortcut; no offline camera access is claimed. The guide was checked at phone width against Apple’s current instructions.
- Six HTTP tests pass, including the local manifest and PNG signature. JavaScript syntax and optimized iOS compilation are checked for version **0.8.0 (9)**. No capture, detection or lap-crossing algorithm changes are included.

## Track-masked detection, stationary grace and louder bounds alert

- Acquisition and reacquisition now use a cached scanline mask from the saved outer boundary minus the infield. Masked pixels are excluded from motion compensation, scene-change statistics, candidate ranking and idle recording triggers. Existing identities can still leave the mask, preserving bounds monitoring. The browser shades excluded areas and retains editable geometry.
- New checks cover concave masks/infield holes, large moving feet outside the course while a car moves inside it, rejecting outside manual seeds, inside-lane acquisition, short-stop retention and eventual release, preserving a known car’s bounds alert outside the acquisition region, and rejecting idle recording triggers from excluded movement. Acquisition still requires motion. An established, visually valid target now has a bounded 10-second stationary grace; size/displacement checks reject abrupt Vision jumps.
- The stronger three-burst 950/1400 Hz alert has its own level and pauses/resumes speech. PCM checks verify near-full-scale headroom without clipping and RMS above 18,000 sample units. This is an electrical signal check; perceived speaker loudness needs an on-device listening check.
- The source clip still reports practice at **1.8667 s**, no completed timed laps (no stop/countdown in this clip), and zero bounds incidents. Tracked observations increased from **717/788 (91%)** to **741/788 (94%)** for this clip. This is not a general tracking-accuracy or sustained-performance claim.
- Stopped-session result restoration is bounded, validated, revision checked and rejects overwriting nonempty or running races, allowing an app update to retain completed results. No private recordings or user result files are committed.
- All **58 tests pass**. Version **0.9.0 (10)** is built with optimized iOS settings and strict signature checks. Browser fixture checks confirm the shaded region and separate speech/alert levels. Device installation retains the saved course, settings and stopped-session results; physical feet/stop behavior and perceived loudness remain on-track checks.

## Known limitations

- M1/M2 prototype: no authentication/TLS, full-resolution snapshot, full-resolution production recording, full calibration, automatic multi-car tracking or drift scoring. No WebRTC/HLS.
- Camera defaults and supported formats must be verified on the actual device. Simulator cannot emulate the physical rear ultra-wide lens.
- The snapshot reuses the stream JPEG to preserve one encode per frame. A separate full-resolution request path is M3.
- The web viewer now includes camera/stream/audio/screen settings, explicit race sessions, atomic editable/deletable course drafts, and recording management. Initial OS permissions and port setup remain native.
- The app must remain foregrounded; screen lock/background pauses capture and server. Dim mode avoids locking.
- Native camera/stream settings are session-local and reset on relaunch. Wi-Fi IPv4 URL discovery currently uses iPhone interface en0; IPv6-only networks are not covered.
- Listener failures show an error and have a manual Restart server action. Network changes trigger automatic restart; the browser must use the new URL after an IP address change.
- Thermal policy is a safeguard, not a validated sustained performance guarantee. 1080p/30, 4K and 60 FPS have no measured device results yet.

## Concise lap announcements and boundary counts — 0.10.0 (11)

- Lap results use the short “Lap 3, 10.64” phrasing, with a higher speech rate and priority over queued detection cues. A new best adds “Best.” Countdown timing is unchanged. Physical spoken intelligibility during driving remains a user check.
- Each confirmed off-track excursion increments the current lap once. Stable reentry rearms counting; loss/reacquisition outside does not create another excursion. Counts use first outside capture PTS, including confirmations delayed across a lap transition. Practice counts do not carry into timed lap 1. No penalties are applied.
- API snapshots, replay output, lap/debug events and completed-lap results carry optional boundary counts. Unknown legacy/unmonitored counts remain unknown. Session totals remain independent and include practice/waiting incidents.
- Local fixture browser check: a synthetic lap displayed 12.34 s and 2 crossings; session total was 2. A 390 × 720 fullscreen check retained timer, lap count, lap exits and Start/Stop/Reset controls without overflow.

- Validation: all 62 Swift package tests passed, including capture-time lap attribution, legacy decoding, practice isolation and excursion rearming through tracking loss. Signed Release iOS build and strict deep code signature verification passed; bundled viewer matches source.

- Installed and launched 0.10.0 (11) over the paired iPhone’s Wi-Fi connection. Restored saved camera settings/course and completed results, and verified the new results table in the viewer served by the phone. Existing counts were reconstructed only where the full saved incident history was available; the race remains stopped.

## Audio onset, boundary recovery and recording controls — 0.10.1 (12)

- Reviewed the latest six finalized phone logs and a 107.47-second silent phone recording around the last completed laps. Logs showed brief losses and long holding periods. Local frame inspection showed the moving car continuing around the course while the prior box remained on tape. The footage has no microphone track, so it cannot verify clipped spoken audio.
- Speech now activates a consistent playback mode and adds a 0.30-second pre-utterance lead-in. Pending utterances are tracked by identity: cancellation/finish callbacks from an old priority cue cannot deactivate the session for its replacement. Live first-syllable audibility remains a physical listening check.
- Recovery admits motion in a small window around a recently established car near the tape for at most two seconds. Initial acquisition and idle recording remain masked. Two consecutive nearby size/appearance-matched motion proposals can reseed a drifting Vision box. Every reseed breaks crossing continuity; missing crossings remain uninferred. Loss reasons are included in frame logs.
- Same-source macOS Release replay comparison (1,612 frames): initial searching remained 308 frames; reacquiring fell from 616 to 66; tracking/holding boxes increased from 688 to 1,238. These are box-availability counts, not ground-truth identity accuracy or iPhone throughput. Spot checks at 30/40/55/70 seconds showed the revised box on the moving car; the old box had expanded onto tape at 40 seconds and was absent at 55/70. Replays ran 56.4 and 67.3 seconds on this Mac under different concurrent workloads; no speed improvement is claimed.
- Original save/disarm HTTP requests returned 202 during idle and active recording checks, so the exact user-reported web error was not reproduced. Saving an idle/disarmed segment is now harmless, recording buttons wait for settings and serialize actions, and success acknowledgements are separated from file-list refresh failures. Rejected device commands now log their reason when recording is active. New tests cover segment rotation, continued armed writing and repeated save/disarm without losing finalized files.

- Validation: all 65 Swift package tests passed; clean signed Release iOS build and final native incremental build passed; strict deep signature verification passed and bundled viewer matches source. Installed/launched 0.10.1 (12) on the paired iPhone over Wi-Fi, preserving the latest saved geometry/settings. Actual browser Save segment and Disarm & save each produced a finalized MOV/JSONL pair; rearmed recording afterward. No saved phone recordings were deleted.

## Observed finish-line crossing confirmation — 0.10.2 (13)

- The investigated phone log showed a forward finite-line intersection, followed by a Vision-confidence loss one frame later, before the car reached the 0.003 hysteresis distance. Recovery occurred about 0.07 seconds after loss. The earlier timer discarded this observed but unconfirmed crossing.
- Timed laps now retain one already-observed intersection for at most 0.20 seconds from the last valid observation. Two new observations must be nearby, beyond the outgoing hysteresis threshold, project onto the finite gate, and have a plausible box area ratio (0.5–2 if boxes were supplied). Interpolation anchors are always discarded across loss; no intersection is created from points on opposite sides of a gap. Manual changes/reset/stop/geometry changes and practice/countdown retain their hard-reset behavior.
- Added deterministic `TrackingReplay --observations INPUT.jsonl OUTPUT.json` mode. Against the actual saved phone centers and acquisition markers, it reproduces all three recorded lap times exactly, then confirms the missed fourth in 9.716724 seconds using its pre-loss capture-clock intersection. Confirmation happens later; it does not move the lap timestamp. This is timer replay evidence, not new physical accuracy or tracking-performance measurement.
- Boundary incidents observed after an intersection but before delayed confirmation are carried into the next lap and relabeled in bounded incident history. Completed-lap debug events include confirmation capture PTS and delay for future diagnosis.

- Validation: all 70 Swift package tests passed, including delayed confirmation/original PTS, duplicate prevention, gap-only crossings, expired/distant/wrong-side/scale-mismatched recovery, hard resets, practice and boundary attribution. Clean signed Release iOS build and strict signature verification passed. Installed/launched 0.10.2 (13) over Wi-Fi; camera, latest geometry, settings and the three existing results verified after restoration. The fourth replay lap was not inserted into saved race history. Next-session physical confirmation remains a live driving check.

## Measured motion handoff — 0.10.3 (14)

- An established car can briefly continue on current-frame motion measurements when Vision confidence or geometry is rejected. The previous motion proposal must have agreed with an accepted Vision box; the current proposal must be unique and match position, size and darkness. No extrapolated box is published. Capture gaps, initial acquisition, stationary/countdown hold, ambiguous/stale evidence and unsupported motion cannot use this path.
- Support is limited to 0.15 seconds old, the previous accepted observation to 0.10 seconds old, and the handoff to 0.25 seconds until two stable Vision frames rearm it. Motion detection normally remains 15 Hz while tracking; a rejected Vision frame can request one extra current-frame scan. Work remains serial and bounded. Ordinary uncertain drift corrections still mark acquisition and break interpolation continuity.
- Frame logs now distinguish `vision`, `motion` and `motionCorrection` and retain raw Vision confidence, including rejection. The generic confidence value for motion handoff does not claim a new high-confidence Vision result.
- Same-source macOS Release replay on the latest 85.20-second, 1,278-frame video: initial searching stayed 98 frames; reacquiring decreased from 55 to 43 (21.8%); accepted boxes increased from 1,125 to 1,137. Three frames used measured motion handoff, with raw Vision confidences about 0.52. Visual checks of all three showed boxes on the moving car. Both replays counted four laps; resulting lap-time changes were below one recorded-frame interval. This is a modest replay improvement, not elimination of loss or ground-truth timing validation. Mac replay runtimes of 46.9/45.5 seconds were under different workloads; no performance improvement is claimed.
- All 75 Swift package tests passed. New policy tests reject stationary, ambiguous, distant, appearance/scale-mismatched, stale and missing evidence, bound repeated handoff, require stable Vision to rearm and preserve legacy log decoding. Clean signed Release device build passed. Live iPhone driving validation remains necessary.

- Installed/launched 0.10.3 (14) on the paired iPhone over Wi-Fi. Strict code signature verification passed. Verified live capture and restored the saved course, camera/audio/recording preferences and three existing lap results; the session remains stopped. No saved recordings were deleted.

## Dual-camera capture assessment — 0.10.4 (15)

- Verified the paired phone reports a supported physical wide/ultra-wide MultiCam device set. Added read-only capability/formats diagnostics and a stopped-session two-second capture probe. Probe frames never enter the race/stream/recording pipeline; only scalar per-camera diagnostics are retained.
- Actual simultaneous 720p/15 probe: wide 31 frames at 14.999 FPS; ultra-wide 29 frames at 15.001 FPS. Hardware cost 0.50; system pressure cost about 0.334. These are short capture-only results, not dual Vision throughput or sustainable thermal measurements. Both cameras' first/last capture PTS are retained privately for diagnosis; no callback synchronization or timing accuracy is claimed.
- Sequential fixed-tripod snapshots show the wide lens includes the start/finish strip with greater detail but cannot cover the whole course. The selected original camera and all saved course/results/settings were restored and verified. Dual-camera racing/fusion remains off pending calibration, association and sustained validation, as documented in DUAL_CAMERA.md.
- All 75 Swift package tests passed; signed Release iOS build and strict code signature verification passed. Installed/launched 0.10.4 (15) over Wi-Fi and exercised the real diagnostic HTTP command. User-owned `.swiftpm` files and private snapshots/probe JSON were not changed or committed.

## Track layout and touch editing — 0.11.0 (16)

- Reproduced repeated closed-outline failures from the latest private phone logs and camera image. Cone markers cover parts of the far border; contour dilation also reduced the apparent enclosed-floor fraction. Track detection now combines supported faded/strong border color and nearby pink/orange cone bases, validating original floor evidence separately from the dilated contour. A local color-contrast guard removes lighting-only doorway/cabinet branches observed during native-device validation. No large occlusions are reconstructed.
- Added `detectTrack` while retaining `detectTape` compatibility; requests remain one-shot, stopped-session, staged and explicitly saved. Replay supports local still images as well as video, and native scans emit bounded diagnostic messages.
- The final native original-buffer scan on the paired iPhone produced a 21-point outer boundary and 20-point infield with eight supported marker components in **155.0 ms**. Browser inspection confirmed the doorway/cabinet were excluded. Parked trucks still obscure border sections; these need review/editing. The cross-strip was not uniquely supported, so no gate was invented; manual start/finish remains necessary for this scene. This single calibration measurement is not sustained racing throughput or general semantic-track accuracy.
- Disabled viewer text/image selection, native image dragging and WebKit touch callouts. Increased coarse-pointer handles and touch hit areas; pointer ownership/cancellation prevents secondary touches from disturbing a drag. Browser drag and Undo restored the original boundary point, with `user-select:none`, `pointer-events:none` on the stream and editing `touch-action:none`. Physical Safari long-press behavior still needs user confirmation.
- Validation: the 76-test full run passed every suite except one HTTP test blocked by the development fixture using its port. After stopping the fixture, all six HTTP tests passed. All five detector tests passed again after the final color filter, including cone-covered versus unsupported gaps, warm lighting, rejected solid/no-border images, staged save and legacy command compatibility. JavaScript syntax, clean signed Release iOS build, strict signature verification and bundled viewer comparison passed. Installed/launched over Wi-Fi; preserved all camera/audio/recording preferences and verified setup stayed inactive. Current course/results were empty before deployment and remain unchanged; the detected proposal is unsaved. Private media/logs and user-owned `.swiftpm` files are excluded from this commit.

## Reference-scored calibration — 0.12.0 (18)

This initial batch is superseded by the gate-audit correction in 0.12.1 below: one incorrect gate was missed by the original aggregate acceptance check.

- Built the dependency-free `TrackBenchmark` executable and core scorer. Inputs are bounded original-recording BGRA frames, private normalized course labels and explicit ignored occlusion regions. Reports fingerprint source pixels, labels, manifests and the executable; enforce recording-session and exact-duplicate split isolation; penalize abstentions in positive overlap; score symmetric boundary distance, false infield exclusion and finite gates; export a local pink-reference/green-prediction gallery. Imported proposals support later model comparisons.
- The frozen corpus has **31 cases**: 12 captured frames from four recordings of the same fixed course/view (9 development, 3 held out), six same-session cropped room challenges and 13 procedural tests (7 positive color/layout cases, 6 negatives). The user-approved reference was visually checked against each recording's camera pose. Short parked-car occlusions are ignored. Crops and procedural cases are derived challenges, not independent real camera scenes or a training dataset. Private images, normalized course coordinates and reports stay under ignored `edit/`.
- Iteration 1 selected one dominant ribbon family: synthetic success improved but all nine real development frames failed. Iteration 2 tested multiple families but still failed the real cases. Neither was shipped. The retained batch adds local support for faded chromatic evidence, bounded geometry ranking across up to three observed hue families plus neutral and optional legacy-blue hypotheses, and observed ribbon-midpoint fitting. Blue is not required: red/green/white/charcoal/yellow challenges are supported. Calibration remains one-shot and never consumes reference geometry during inference.

| Metric | Legacy baseline | Retained adaptive batch |
| --- | ---: | ---: |
| Real positive detections | 11/12 | 12/12 |
| Mean visible real drivable IoU, abstentions included | 0.650 | 0.759 |
| Development real IoU | 0.642 | 0.765 |
| Held-out recording real IoU | 0.673 | 0.740 |
| Procedural positive detections | 2/7 | 7/7 |
| Procedural mean IoU | 0.244 | 0.899 |
| False accepted cropped-room/procedural negatives | 0/12 | 0/12 |
| Correct real gates within 10 pixels / 15 degrees | 0/12 | 0/12 |
| Correct procedural gates within the same tolerance | 2/7 | 7/7 |

- These are small fixed-view calibration results, not generalization to arbitrary tracks or lap-timing accuracy. One development frame regressed by 0.052 IoU and a held-out frame by 0.003; aggregate gains do not mean every proposal improves. Mean false infield exclusion on real visible driving area rose from 0.0008 to 0.0049. The comparator surfaces these regressions. Real cross-strip placement remains unresolved around the occluded infield; support requirements were not relaxed to manufacture gates. Full calibration and trained semantic recognition remain future work.
- All **85 optimized Swift tests passed**, including scorer identity/order invariance, abstention/negative handling, ignored uncertainty, false-infield penalties and four non-blue paint colors. CLI checks verified perfect reference imports, rejected session leakage and rejected same-pixel cross-split leakage. Clean signed Release iOS build, strict code-signature verification and bundled viewer comparison passed. Installed/launched 0.12.0 (18), preserving the latest saved course/settings and zero lap results; no proposal was applied.
- **Live device limitation:** by validation time the room lights were off. All three original-buffer device scans declined to propose a track. Measured scan times were 5156 ms cold, 1574/1608 ms afterward; these are failed low-light calibration costs, not accuracy or sustained-performance claims. The saved course remained unchanged and setup inactive. Brighter original-recording results above must not be presented as a successful live low-light test.
- Reviewed SAM 2, MobileSAM and EdgeSAM upstream source/license/deployment information in VISION_MODELS.md. No weights were downloaded, no model was trained and no third-party app dependency was added. Pretrained segmentation comparisons are the next candidate experiment; the new scorer supports them.

## Gate audit and fresh holdout — 0.12.1 (19)

- Final audit found that the comparator tracked correct-gate counts but omitted incorrect proposed gates from its acceptance guard. In 0.12.0 one real held-out proposal followed an inner-border corner instead of the approved cross-strip (48.9-pixel endpoint error, 39.2-degree angle error). The corrected comparator rejects that earlier batch. Incorrect-gate counts are now explicit and cannot increase in an accepted batch.
- Added a conservative endpoint-transversality check against every border segment within the six-pixel endpoint uncertainty neighborhood. A strip following another incident edge at a corner is ambiguous and requires manual placement. A new regression test reproduces the corner-continuation case. No support/continuity requirement was weakened.
- Because that failure was inspected to develop the correction, its recording and derived crops were promoted to development/regression cases. Added three frames and three room crops from a previously unscored fifth recording as the new held-out set, after visually checking unchanged camera pose. The final **37-case** corpus contains 15 captured positives, 9 same-session cropped-source negatives, 7 procedural positives and 6 procedural negatives. It still covers one fixed real course/view, not arbitrary tracks.

| Final metric | Legacy evidence baseline | Adaptive |
| --- | ---: | ---: |
| Real detections | 14/15 | 15/15 |
| Mean visible real drivable IoU | 0.672 | 0.761 |
| Fresh held-out recording IoU | 0.759 | 0.771 |
| Incorrect proposed real gates | 0/15 | 0/15 |
| Correct real gates | 0/15 | 0/15 |
| Procedural detections / correct gates | 2/7 | 7/7 |
| Procedural mean IoU | 0.244 | 0.899 |
| False accepted cropped-source/procedural negatives | 0/15 | 0/15 |

- Both comparison batches pass the corrected acceptance guard. Some individual overlaps still regress; visible false-infield exclusion averages 0.0045 for adaptive versus 0.0009 for legacy. Real gate detection and live low-light calibration remain unresolved; rejected gates are not counted as successful timing calibration. No custom model training or reference-coordinate inference was introduced.
- All **86 optimized Swift tests passed**, the signed iOS build and strict signature verification passed, and 0.12.1 (19) was installed/launched with the saved course/settings restored. The three failed low-light native calibration measurements above belong to 0.12.0; they are not replaced by offline benchmark improvements or claimed as a successful live test.

- Final 0.12.1 original-buffer device check: failed in 1525.6 ms under the same low-light conditions. Saved course/settings were verified unchanged, and the session remained stopped.

## Pinch editing — 0.12.2 (20)

- Added browser-only 1–6× two-finger zoom and pan while editing, including fullscreen, with Fit view and desktop Ctrl-wheel/trackpad zoom. Photo and SVG share the same coordinate transform; handles/strokes remain screen-sized. Zoom is not saved as course geometry and does not crop capture, CV or recordings. Save/cancel resets the view.
- A second touch rolls back a tentative drag, draw or edge insertion before beginning navigation. Geometry editing waits until both fingers lift; cancellation/lost capture clears ownership. Pan is bounded to the image, resize/fullscreen recomputes bounds, and edit actions are disabled during an active gesture. Existing image-selection/callout suppression remains.
- Verified real CDP multi-touch input against the local native HTTP fixture in a 390×844 Chrome viewport: pinch from 1× to 1.8×, pan by 10/20 screen pixels, lift one finger without editing, then zoomed single-finger movement by 15/10 pixels and Undo. Confirmed inverse coordinate deltas, 6×/1× clamps, no pinch history entries, preserved Redo, rolled-back edge insertion, fullscreen zoom/Fit and Save at 2.7×. The server received exactly the original outer/infield/gate coordinates and stayed inactive. No browser console errors were recorded. Browser viewport/touch emulation were restored afterward. This is mobile touch emulation, not a physical Safari gesture test.
- JavaScript syntax and all six HTTP/resource tests passed. Clean signed Release iOS build, strict signature verification and bundled/served HTML comparisons passed. Installed/launched 0.12.2 (20) over Wi-Fi and verified the latest saved course, zero lap results, incident counts and camera/audio/recording preferences were preserved. The race remains stopped. No saved recordings were deleted.

## Daylight faded-marker recovery — 0.12.3 (21)

- Reproduced the reported failure with the room visibly lit: **0/3 live original-buffer scans** produced a course (908/842/850 ms). Three frames from the corresponding original recording also failed. The color evidence omitted the pale cone row on the far border, leaving the enclosing outline open. This was a daylight color/contrast failure, not evidence that the room needed more light.
- Added a bounded second marker-evidence pass for weak local magenta contrast against the surrounding floor. It runs only if all conservative course hypotheses fail. Ground-contact component size, visible-border anchoring, maximum gap repair, polygon validity and gate support requirements remain in force. A brightness-only attempt and an unconditional weak-marker union were rejected: the former damaged old outlines, and the latter sometimes excluded the driving lane as infield.
- The three development frames now produce valid outer/infield proposals, mean visible drivable IoU **0.922** against the approved outline. Three frames from a newer, previously unused recording produced **3/3 proposals, IoU 0.930**. Both recordings use the same fixed track/view; this is a regression experiment, not general track-recognition accuracy. No model was trained and no package was added.
- All **37 previous benchmark decisions and proposal coordinates are identical**, including 15/15 captured course detections, 7/7 procedural detections and zero accepted courses on 15 room/procedural negatives. The new unit regression reproduces a faded cone face that the saturated evidence misses, verifies supported closure, and still rejects the same gap without a visible cone or a cone without any border.
- All **87 optimized Swift tests passed**. Clean signed Release iOS build, strict signature verification and bundled web-resource comparison passed. Installed/launched **0.12.3 (21)** on the iPhone; verified camera/stream/audio/recording settings, active saved boundaries and zero lap/incident results were preserved.
- **Live retest: 3/3 original-buffer scans ready**, each with valid outer and infield polygons; measured calibration costs **976/1098/1045 ms**. Saved boundaries/revision stayed unchanged and the race stayed stopped; test proposals were explicitly discarded. The actual device proposals scored **0.930 mean visible drivable IoU** against recording frames matched through capture PTS/video-zero mapping, and the overlay was visually checked. These are one-shot scan measurements, not sustained CV/racing performance.
- The real start/finish strip remains unresolved: no gate was proposed in these daylight tests. Manual placement remains required; support checks were not weakened to manufacture a timing gate. Private original recordings, logs, scorer references and overlays remain ignored under `edit/light-retest/`.

## Tracking drift review and event evidence — 0.13.0 (22)

- Reviewed the latest original 93.835-second recording with capture-clock logs: four real-device completed laps, two boundary incidents, two short Vision-confidence gaps during practice and a later long wrong-target hold. At about 65–67 seconds the phone's box progressively grew onto the lower infield tape; its area eventually reached roughly 0.03 normalized image area while confidence stayed around 0.95. At 78.668 seconds `stationaryTimeout` finally cleared it; a fresh acquisition followed at 78.868. The lap-four boundary alert at 66.868 seconds was based on that incorrect tape-centered box, not the actual moving car. The practice alert at 19.800 seconds also exposes saved geometry cutting inside the visible far course edge. No historical lap/incident results or saved geometry were silently corrected.
- Added an independent motion-sized scale anchor. Previous-frame Vision dimensions cannot ratchet the permitted scale upward indefinitely. Only a unique nearby compatible measured motion proposal updates the anchor; gross scale drift goes through the existing bounded measured-motion continuation or loses the track with `visionScaleDrift`. The 10-second stopped-car retention remains for a plausible already-acquired box. A recorded example anchored at the valid 64-second box exceeds the new 3× area limit at 66.268 seconds, before the false alert; this is an observation-based guard example, not proof of identical live reacquisition behavior.
- Boundary center uncertainty now scales conservatively with the smaller car-box dimension (quarter-size, bounded 0.003–0.012 normalized), rather than using only a tiny fixed band. Clearly outside centers still require observed dwell and count once per excursion. Geometry is unchanged; a saved edge that cuts the actual lane still needs manual correction. Unit checks distinguish near-tape jitter from a clear excursion.
- Added independent event JPEG/JSON pairs for confirmed boundary incidents, practice/launch crossings and completed laps. Annotated confirmation frames include their own measured car box, saved course and gate. Metadata distinguishes measured event capture PTS from photo capture PTS, delay and lap/incident identity, and retains the snapshot. No image is synthesized at an interpolated crossing. At most two original buffers await off-thread work; retain at most 200 finalized photo pairs with the existing disk/free-space bounds. Video can remain disarmed. Recordings supports lazy previews, lap/incident captions, metadata export and pair/bulk deletion, including photos.
- Actual recorded replay exercised the shared RaceEngine and photo selection, producing four JPEG/JSON evidence pairs (practice, launch, two macOS-replayed completed laps), with measured confirmation delays 0.231/0.052/0.101/0.061 seconds. **macOS re-tracking does not reproduce the iPhone exactly:** both old and guarded replays completed only two laps and neither recreated the phone's long tape hold. This recording is compressed/15 Hz and Vision differs by platform; do not claim the loss is eliminated from these results. The new uncertainty band suppressed the replay's near-edge practice alert. A newly driven iPhone race remains required to validate recovery and boundary precision.
- Offline comparison initialized CSRT, KCF and pretrained NanoTrack v2 once from the same actual acquisition. CSRT switched to the parked blue car by the 16-second review frame; KCF returned only 12 boxes. NanoTrack followed the moving car in 16 visually inspected review frames, including the phone's 66–78-second failure window. It returned 1,315 boxes, but this is not a labeled full-frame accuracy score. A pinned-model/hash-reporting CLI is included; weights, Python environment, video and logs remain private/ignored. See VISION_MODELS.md for provenance, limits and the proposed native Core ML evaluation. No third-party runtime or model was added to the app.
- Session start now dims the native iPhone screen through the shared command path; manual phone/web restore remains available. Verified on the actual iPhone that Start session sets `dimScreen=true`, then stopped and restored all four laps/two incidents, saved course and camera/stream/audio/recording preferences. This is a functional check, not measured thermal improvement. All 91 optimized Swift tests passed, including new gradual-scale drift, near-edge uncertainty and photo capture/export/deletion checks. A first loaded test run had a listener timeout and insufficient recorded duration; a subsequent full run passed, and the final photo-pair deletion assertions also passed in a full 91-test run.
- Clean signed Release iOS build and strict signature/resource checks passed. Browser fixture verified a 1280×720 photo loads with its lap/delay caption. Physical iPhone Safari photo rendering and sustained racing/thermal behavior have not been validated in this change.
