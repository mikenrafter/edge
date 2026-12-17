# #1177 captures

Build: `7d2aacd84fb5bfe2762066b576c7a8c50e431c87` (stack4/l2), unchanged during capture.
Method: Flutter 3.41.6 widget test (`flutter_tester`, no device), 411 × 891 logical pixels at 1×, bundled Manrope fonts, light theme. A frame is saved every 20 ms of the test clock. The dark bar at the bottom is part of the capture: START marks when the controlled read begins and STOP when it completes. Each GIF holds the first frame for 2 s before START and the settled last frame for 2 s at the end. Timings are controlled test delays, not phone timings. `receipts.json` has the hash of every frame and GIF.
Synthetic data: the test repository `test/support/loading_tabs_repo.dart` at this build (profile name Alex, recovery 73 today, 41 yesterday, 29 the day before; sleep 7h 17m and 4h 41m). It holds chosen reads until the harness releases them. It has no activity data, so the Detected activities card shows its load error in every Home frame.
Screens: production `HomeScreen(hour: 9)` and `SleepDetail(embedded: true)`. The `-reduced` files run the same scene with `disableAnimations`.
Harness: `pass2/capture/l2_capture_test.dart` with `recorder.dart`.

## home-dates.gif, home-dates-reduced.gif

Home shows today (73). At START the date switcher picks yesterday and that read is held. At 300 ms, before it returns, the switcher picks the day before. That read returns at 700 ms and shows 29. Yesterday's read returns late at 900 ms with 41 and is ignored. The date switcher stays usable throughout.

## sleep-dates.gif, sleep-dates-reduced.gif

Sleep shows last night (7h 17m). At START the switcher picks the night before and that read is held. At 300 ms the switcher goes back to last night. Last night's read returns at 700 ms. The older night's read returns late at 900 ms with 4h 41m and is ignored.
