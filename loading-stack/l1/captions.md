# #1175 captures

Build: `a765cc11b1726825904e68257fb2e868e520fbc9` (stack4/l1), unchanged during capture.
Method: Flutter 3.41.6 widget test (`flutter_tester`, no device), 411 × 891 logical pixels at 1×, bundled Manrope fonts, light theme. A frame is saved every 20 ms of the test clock. The dark bar at the bottom is part of the capture: START marks when the controlled read begins and STOP when it completes. Each GIF holds the first frame for 2 s before START and the settled last frame for 2 s at the end. Timings are controlled test delays, not phone timings. `receipts.json` has the hash of every frame and GIF.
Synthetic data: a resting heart rate card with made-up values (52, 73, 41 bpm) and numbered text rows. Each GIF shows standard motion on the left and reduced motion (`disableAnimations`) on the right, both running the production `PendingContent` or `SettlingHeight`.
Harness: `pass2/capture/l1_capture_test.dart` with `recorder.dart`, run by `run_capture.py`, encoded by `loading-parity/encode-gif.py` through `finalize.py`.

## gallery-cases.png

The three loading cases this PR adds to the component gallery (`reading_pending`, `reading_status`, `reading_retry`), rendered from `componentCases()` as the gallery lists them.

## first-visit-80.gif

First visit, read finishes at 80 ms. Both sides keep the placeholder until 200 ms. Standard motion then fades the placeholder out and the value in, settled by about 700 ms. Reduced motion shows the value at 200 ms with no fade.

## first-visit-600.gif

First visit, read finishes at 600 ms. The placeholder stays until the read completes, then the value appears: with a fade on the left, at once on the right.

## refresh-120.gif

Refresh of a shown value (73 to 41), read finishes at 120 ms. Standard motion fades the old value out over 250 ms. The result is ready by then, so no placeholder appears and 41 fades in. Reduced motion keeps 73 fully visible for 250 ms, then shows 41.

## refresh-600.gif

Refresh with a 600 ms read. The old value fades for 250 ms, placeholders show until the read completes at 600 ms, then 41 appears. Reduced motion skips both fades: 73 for 250 ms, placeholders, then 41.

## settling-height.gif

A card grows from one to four rows, then shrinks back at 1000 ms. With standard motion the card and the content below it settle over 200 ms. With reduced motion the height changes in one frame.
