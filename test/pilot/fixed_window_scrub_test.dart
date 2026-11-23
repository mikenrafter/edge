import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:openstrap_edge/pilot/alarm_pilot.dart';
import 'package:openstrap_edge/pilot/alarm_screen.dart';
import 'package:openstrap_edge/pilot/pilot_flags.dart';
import 'package:openstrap_edge/pilot/timeline_chart.dart';
import 'package:openstrap_edge/pilot/timeline_policy.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/ui2/day_timeline/day_graph.dart';
import 'package:openstrap_edge/ui2/day_timeline/timeline_controller.dart';
import 'package:openstrap_edge/ui2/grammar.dart';
import 'package:openstrap_edge/ui2/screens/sleep_detail.dart';
import '../support/sleep_disclosures.dart';
import '../wake_journal/wake_widgets_test.dart' show sleepFixture, pumpWakePage;
import 'screens_test.dart' show pump;

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.reload();
  });

  for (final timelines in [false, true]) {
    // why: the fixed night must read on drag in either pilot configuration.
    // # catches: restoring the pilot-only hold gate or clearing on lift.
    testWidgets('hypnogram immediately scrubs and retains on lift, timelines $timelines', (t) async {
      await PilotFlags.set(PilotFlag.timelines, timelines);
      await pumpWakePage(t, SleepDetail(data: sleepFixture()));
      await openSleepDisclosures(t);
      final plot = find.byWidgetPredicate((w) => w is Scrubber && w.label == 'Hypnogram');
      expect(plot, findsOneWidget);
      await t.ensureVisible(plot);
      await t.pumpAndSettle();
      final rect = t.getRect(plot);
      final g = await t.startGesture(Offset(rect.left + rect.width * .25, rect.center.dy));
      await g.moveBy(Offset(rect.width * .5, 0));
      await t.pump(); // no hold time elapses
      final selected = t.widget<Scrubber>(plot).value;
      expect(selected, closeTo(.75, .01));
      await g.up();
      await t.pump();
      expect(t.widget<Scrubber>(plot).value, selected);
    });
  }

  // why: the dormant compact card is still a fixed window inside a tap target.
  // # catches: restoring hold:true, which loses the drag to the card gesture.
  testWidgets('compact trend scrubs immediately while a tap still opens it', (t) async {
    var opens = 0;
    await pump(t, Scaffold(body: TrendCard('Resting HR', '60', 'bpm', '', 'Week',
      const [50, 60, 70], Colors.blue, dayOf: (i) => 'Day $i', onTap: () => opens++)));
    final plot = find.byType(Scrubber);
    final rect = t.getRect(plot);
    final g = await t.startGesture(Offset(rect.left + rect.width * .25, rect.center.dy));
    await g.moveBy(Offset(rect.width * .6, 0));
    await t.pump();
    expect(t.widget<Scrubber>(plot).value, 1); // .85 of 2 intervals rounds to slot 2
    expect(opens, 0);
    await g.up(); await t.pump();
    expect(t.widget<Scrubber>(plot).value, null);
    await t.tap(find.byType(TrendCard)); await t.pump();
    expect(opens, 1);
  });

  // why: the real alarm-list card has no usable pan window.
  // # catches: leaving overview charts on the 300ms hold-and-pan path.
  testWidgets('alarm list overview drag scrubs immediately without panning', (t) async {
    await pump(t, PilotAlarmScreen(now: DateTime(2026, 11, 23, 5),
      alarms: [PilotAlarm(id:'a', label:'Work', type: PilotAlarmType.plain)], onSave: (_) async {}));
    final chart = t.widget<PilotTimelineChart>(find.byType(PilotTimelineChart));
    expect(chart.overview, true);
    final view = chart.controller.view;
    final plot = find.byKey(const ValueKey('pilot-timeline-plot'));
    final rect = t.getRect(plot);
    final g = await t.startGesture(Offset(rect.left + rect.width * .25, rect.center.dy));
    await g.moveBy(Offset(rect.width * .5, 0)); await t.pump();
    // Alarm home bounds are full hours, hence .75 lands on a 5-minute tick.
    final expected = (view.at(.75) / 300).round() * 300.0;
    expect(chart.controller.scrub, expected);
    expect(chart.interaction.handScrubbing, true);
    expect(chart.controller.view, view);
    await g.up(); await t.pump();
    expect(chart.controller.scrub, null);
    expect(find.byType(PilotAlarmEditor), findsNothing);
    await t.tap(plot); await t.pumpAndSettle();
    expect(find.byType(PilotAlarmEditor), findsOneWidget);
  });

  // why: editors need window navigation before holding to inspect a value.
  // # catches: enabling immediate scrubbing for every PilotTimelineChart.
  testWidgets('non-overview pans immediately and scrubs only after 300ms hold', (t) async {
    final c = TimelineController(homeStartSec:0, homeEndSec:86400)..selectRange(20000,50000);
    final interaction = TimelineInteraction(retention:PilotScrub.temporary);
    await pump(t, Scaffold(body:PilotTimelineChart(controller:c, graph:const DayGraph(), interaction:interaction)));
    final plot = find.byKey(const ValueKey('pilot-timeline-plot'));
    final rect = t.getRect(plot), view = c.view;
    final g = await t.startGesture(rect.center);
    await g.moveBy(Offset(rect.width * .1, 0)); await t.pump();
    expect(c.view.start, closeTo(view.start - view.span * .1, .001));
    expect(c.scrub, null); expect(interaction.handScrubbing, false);
    await g.up(); await t.pumpAndSettle();
    final held = await t.startGesture(rect.center);
    await t.pump(const Duration(milliseconds:299));
    expect(c.scrub, null);
    final heldView = c.view;
    await t.pump(const Duration(milliseconds:1));
    expect(c.scrub, (heldView.center / 300).round() * 300.0);
    expect(interaction.handScrubbing, true);
    await held.moveBy(Offset(rect.width * .1, 0)); await t.pump();
    expect(c.view, heldView);
    expect(c.scrub, (heldView.at(.6) / 300).round() * 300.0);
    await held.up(); await t.pump(); expect(c.scrub, null);
    await t.pumpWidget(const SizedBox()); c.dispose(); interaction.dispose();
  });
}
