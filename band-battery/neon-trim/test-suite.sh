#!/usr/bin/env bash
set -euo pipefail
# Run from the application repository root with dependencies already available.
flutter test --no-pub --concurrency=1 --reporter expanded \
  test/battery_acceptance_hardening_test.dart \
  test/battery_durability_hardening_test.dart \
  test/battery_report_hardening_test.dart \
  test/battery_ui_hardening_test.dart \
  test/battery_usage_hardening_test.dart \
  test/battery_forecast_test.dart \
  test/battery_audit_policy_test.dart \
  test/battery_pack_event_test.dart \
  test/battery_widget_heartbeat_test.dart \
  test/issue_report_test.dart
