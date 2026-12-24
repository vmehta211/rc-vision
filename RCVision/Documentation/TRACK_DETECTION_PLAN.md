# Reference-driven track detection plan

The user approved a visually interpreted outer perimeter, infield and cross-track start/finish. This defines the intended topology and tape-centerline convention. The private reference and source image stay under ignored `edit/track-improvement/`; do not embed these coordinates or household images in the shipping app. Portions hidden by parked vehicles are estimates, not verified labels.

## Decision

We are developing a classical computer-vision detector, not training custom model weights. First build a measurable, color-independent proposal pipeline. Reconsider a compact segmentation model only if held-out examples show that semantic recognition, rather than geometry extraction or calibration, is the remaining bottleneck. Any eventual inference stays local using Core ML; training tooling is separate from the dependency-free iOS app.

## Short iteration loop

1. Freeze the approved reference and camera/source metadata. Use original capture buffers or decoded original local recordings for detector evaluation; web JPEGs are only reference/display material. Mark visible versus uncertain/occluded boundary spans. Establish current metrics before further changes.
2. Assemble a small private benchmark: initially 12–20 representative original frames across distinct recording sessions, lighting, cars/occlusion and camera views, plus no-track/room-clutter negatives. Annotate changed viewpoints separately. Split by recording session/view, never adjacent frames. Keep final test examples out of tuning. Grow this set when new failures appear.
3. Add one offline evaluation command around the shared detector. Output a compact JSON score table, failure reasons and a small comparison preview. Measure visible drivable-area overlap, visible boundary distance, incorrect infield exclusion, finite gate placement, abstentions, scan time and bounded memory/work. Exclude uncertain hidden spans from geometric accuracy claims. Record automatic coverage alongside accuracy so abstaining on everything cannot win.
4. Replace mandatory blue hue with generic boundary evidence: local brightness/color contrast in any hue, paired edges/ribbons, texture discontinuities and supported rows of markers. Treat color as one optional feature. Suppress broad room edges and unsupported object fragments. Keep the original-buffer, one-shot, 640-pixel limit.
5. Generate a bounded set of candidate course graphs/polygons. Prefer an outer enclosure with an interior island and a connected, non-self-crossing drivable circuit, plausible perspective-varying lane width and direct image support. Use the approved topology as a soft guide, not a fixed outline or pixel template. A center enclosed by a polygon is insufficient to call it infield. Do not invent long hidden borders merely to complete a logical loop.
6. Find the start/finish independently as a uniquely supported transverse connector across that lane, regardless of hue. Reject parallel border ribbons, isolated marks and competing strips. Keep editable manual fallback and explicit Save track; failure preserves saved geometry.
7. Compile once per batch. Run bounded local parameter/algorithm comparisons against development cases; send only the summary table and worst failures to the assistant. Inspect images when a score exposes a structural error. Keep a change only when held-out accuracy improves without increasing false accepted courses/gates; otherwise revert that experiment. Avoid per-tweak phone installs and repeated full log dumps.
8. For the winning batch, run core tests and one optimized signed device build. Validate several explicit original-buffer scans on the phone, review the overlay with the user, preserve saved geometry/settings and measure actual device costs. Publish measured results separately from proposed targets. Never auto-apply calibration or continuously scan during racing.

## When a learned model is justified

If the geometry pipeline repeatedly confuses track boundaries with furniture/floor patterns across held-out views, evaluate fine-tuning a compact segmentation model for drivable surface, borders/markers and background. Bounding-box object detection alone does not provide the required course polygons. Use varied labeled examples from multiple courses and viewpoints, including negative scenes and occlusion labels. Split by course/session; do not call memorizing one approved course generalization. Retain geometric validation, uncertainty and explicit user review after model inference.

Existing footage is the first data source. If broader generalization needs external data, select relevant labeled datasets or appropriately licensed images and record provenance; unrelated web photos are not training labels. No external images or model training are needed for the first evaluation loop. Agree on a dataset and training experiment before paying the annotation/training cost.

## Current work state

The approved reference, benchmark, scorer and first measured iteration are complete. See `Tools/TrackBenchmark/README.md`, RESULTS.md and VISION_MODELS.md. The corpus and reference stay private under ignored `edit/`. The 0.12.0 adaptive batch improves held-out fixed-view overlap and non-blue procedural coverage, but real gate detection and low-light live calibration remain unresolved. Further changes must add independent scenes and preserve split isolation; do not repeatedly tune against the already inspected held-out recording.
