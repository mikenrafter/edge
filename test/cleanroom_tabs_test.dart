// ignore_for_file: depend_on_referenced_packages

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/cleanroom/bench.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  testWidgets(
    'Cleanroom exposes four tabs and keeps writes gated without a band',
    (tester) async {
      // Why: navigating the diagnostic tools must not open a regular Edge route
      // or permit a firmware or haptic write before explicit band approval.
      // # catches: mounting the normal Edge shell or enabling Choose image on launch.
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      await tester.pumpWidget(const CleanroomApp());
      await tester.pumpAndSettle();

      expect(find.byType(NavigationDestination), findsNWidgets(4));
      expect(find.text('No band connected'), findsOneWidget);
      await tester.tap(find.widgetWithText(NavigationDestination, 'Health'));
      await tester.pumpAndSettle();
      final export = find.widgetWithText(
        OutlinedButton,
        'Export session report',
      );
      expect(tester.widget<OutlinedButton>(export).enabled, isFalse);

      await tester.tap(
        find.widgetWithText(NavigationDestination, 'Raw signals'),
      );
      await tester.pumpAndSettle();
      final firmware = find.widgetWithText(OutlinedButton, 'Choose image');
      await tester.scrollUntilVisible(firmware, 280);
      expect(tester.widget<OutlinedButton>(firmware).enabled, isFalse);

      await tester.tap(find.widgetWithText(NavigationDestination, 'Settings'));
      await tester.pumpAndSettle();
      expect(find.text('whoopy cushion'), findsOneWidget);
      expect(
        tester
            .widget<OutlinedButton>(
              find.widgetWithText(OutlinedButton, 'Save log file'),
            )
            .enabled,
        isTrue,
      );
    },
  );
}
