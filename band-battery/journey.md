# Battery usage journey

The main-based audit found percentage history suitable for charts, but historical physical identity and firmware attribution were unavailable. The first usage and report concepts therefore withheld capacity-health claims.

The contextual second mock-up added the route through My devices and the existing Battery row. The approved design uses the app's existing colors, typography and controls. The HTML and its usage/report images are retained in this directory.

Implementation reused accepted BLE observations, the battery table, BatteryForecaster and the existing report writer. Historical rows stayed unattributed. Illustrative per-command events and unsupported since-charge/capacity values were replaced with available charging/firmware context and unavailable readings.

Storage review identified collisions across physical bands and missing timestamp/firmware-knowledge boundaries. The aa27094f fix preserves colliding observations and splits unsupported estimation windows. The 5ce6be009 feature correction made optional-log consent explicit, invalidated expired device estimates and retained actual firmware-window geometry while refreshing.

The 54289a2cc refactor replaced string-based localization dispatch and consolidated repeated test setup. The final targeted verification passed112tests and14-file analysis. All56actual-widget captures are byte-identical to the preceding reviewed version. The diff shrank419lines, with all catalogs retained. Source and synthetic capture hashes accompany the images.
