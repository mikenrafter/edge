#!/usr/bin/env bash
set -euo pipefail
# Run from the application repository root.
flutter analyze --no-pub \
  lib/ble/ble_engine.dart \
  lib/data/db.dart \
  lib/notify/battery_forecast.dart \
  lib/notify/battery_usage.dart \
  lib/state/app_state.dart \
  lib/support/issue_report.dart \
  lib/ui2/profile/battery_usage.dart \
  lib/ui2/profile/devices.dart \
  test/battery_acceptance_hardening_test.dart \
  test/battery_durability_hardening_test.dart \
  test/battery_report_hardening_test.dart \
  test/battery_ui_hardening_test.dart \
  test/battery_usage_hardening_test.dart \
  test/issue_report_test.dart
