# #1210 captures

Build: `89e5ba54e51ee65ddc5a0e09faf7bea3e766f417` (stack4/l3, including the three Home fixes), unchanged during capture.
Method: Flutter 3.41.6 widget test (`flutter_tester`, no device), 411 × 891 logical pixels at 1×, bundled Manrope fonts, light theme. A frame is saved every 20 ms of the test clock. The dark bar at the bottom is part of the capture: START marks when the controlled read begins and STOP when it completes. Each GIF holds the first frame for 2 s before START and the settled last frame for 2 s at the end. Timings are controlled test delays, not phone timings. `receipts.json` has the hash of every frame and GIF.
Synthetic data: the test repository `test/support/loading_tabs_repo.dart` at this build (recovery 73 today, 74 after the refresh, 41 yesterday; sleep 7h 17m; strain 9.8). It holds chosen reads until the harness releases them. It has no activity data, so the Detected activities card shows its load error in every Home frame.
Screen: production `HomeScreen(hour: 9)`. A background read is started with `bumpInsights()`, the call that saved-data changes make. A requested read is started by calling the screen's pull-to-refresh handler.
Harness: `pass2/capture/l3_capture_test.dart` with `recorder.dart`.

## gallery-cases.png

The gallery's loading cases, including the two this PR adds: `reading_accepted` (`AcceptedText`) and `reading_rows` (`Slow` and `ReservedRows` under `ShownScope`).

## home-sections.gif, home-sections-reduced.gif

Home switches from today to yesterday. Strain is read at once. Sleep is held until 300 ms and arrives on its own. Recovery and heart rate are held until 700 ms. Each section leaves its placeholder when its own read returns.

## background-refresh-600.gif

Saved data changes in the background and Home re-reads today, held for 600 ms. No placeholders appear and 73 stays on screen. When the read returns 74, only that figure fades to the new value.

## requested-refresh-600.gif

The wearer pulls to refresh, and the read is held for 600 ms. Every section shows placeholders until the read returns, then shows 74.

## background-vs-requested-300.png

Both refreshes 300 ms after START: background on the left (73 still shown), requested on the right (placeholders).
