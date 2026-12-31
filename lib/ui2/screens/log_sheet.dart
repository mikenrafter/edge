// LOG — one place for everything the user tells the app, and everything they
// start. Home's row opens it; each tile goes to the same screen its own tab
// uses, so nothing here is a second way of doing anything.

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../data/day_label.dart';
import '../../days/core/activity_kind.dart' show ActivityKind;
import '../activity/stopwatch.dart';
import '../ui2.dart';
import 'calm_breathing.dart';
import 'detected_activities.dart' show PendingReview, reviewText;
import 'focus_timer.dart';
import 'home_screen.dart' show buildLogSheet, go;
import 'journal_compose.dart';
import 'log_food.dart';
import 'log_workout.dart';
import 'nutrition_screen.dart' show waterStepMl;
import 'wellness_screen.dart';
import 'workout_screen.dart' show startWorkout;

typedef LogLabels = ({
  String logTitle,
  String logRowSub,
  String logFood,
  String Function(int) logWater,
  String logJournalMood,
  String wellnessTabMedication,
  String wellnessTabHabits,
  String logPastWorkout,
  String logStart,
  String logWorkout,
  String toolBreathe,
  String focusTimerTitle,
  String stopwatchTitle,
  String sleepLiveStart,
});

/// Home's door into [showLogSheet]. Says when a workout the band spotted waits.
Widget logRow(BuildContext c, LogLabels? l) => PendingReview(ActivityKind.workout, (c, n) {
      final p = P.of(c);
      final title = l?.logTitle ?? 'Log';
      final sub = n > 0
          ? reviewText(c, n)
          : (l?.logRowSub ?? 'Food, water, journal, medication');
      return Surface(
        onTap: () => showLogSheet(c),
        child: Row(children: [
          Icon(LucideIcons.plus, size: 22, color: p.on(C.domHome)),
          const SizedBox(width: S.x3),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title,
                  style:
                      F.body.copyWith(color: p.ink, fontWeight: FontWeight.w600)),
              Text(sub, style: F.cap.copyWith(color: p.ink2)),
            ]),
          ),
          if (n > 0) const ReviewDot(),
        ]),
      );
    });

/// The sheet closes first and then runs what was tapped, on [c]: a screen
/// pushed from the sheet's own context would sit under it.
Future<void> showLogSheet(BuildContext c) async {
  final run = await showModalBottomSheet<VoidCallback>(
    context: c,
    isScrollControlled: true,
    useSafeArea: true,
    sheetAnimationStyle: sheetMotion(c),
    backgroundColor: P.of(c).bg,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(R.xxl)),
    ),
    builder: (sheet) => buildLogSheet(sheet, c),
  );
  if (c.mounted) run?.call();
}

class LogSheet extends StatelessWidget {
  const LogSheet({
    super.key,
    required this.home,
    required this.labels,
    required this.inBed,
    required this.water,
    required this.bed,
  });

  final LogLabels? labels;
  final bool inBed;
  final VoidCallback water, bed;

  /// Where the tapped action runs.
  final BuildContext home;

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    final l = labels;
    final ml = waterStepMl;
    void open(Widget w) => go(home, w);
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(S.x4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(l?.logTitle ?? 'Log', style: F.t2.copyWith(color: p.ink)),
          const SizedBox(height: S.x3),
          PendingReview(
            ActivityKind.workout,
            (c, n) => _Tiles([
              _Tile(LucideIcons.utensils, C.domFood, l?.logFood ?? 'Food',
                  () => LogFoodSheet.show(home, date: todayLabel())),
              _Tile(LucideIcons.droplet, C.blue,
                  l?.logWater(ml) ?? 'Water, $ml ml', water),
              _Tile(LucideIcons.notebookPen, C.domMind,
                  l?.logJournalMood ?? 'Journal and mood',
                  () => open(const JournalCompose())),
              _Tile(LucideIcons.pill, C.domMind,
                  l?.wellnessTabMedication ?? 'Medication',
                  () => open(const WellnessScreen())),
              _Tile(LucideIcons.repeat, C.blue,
                  l?.wellnessTabHabits ?? 'Habits',
                  () => open(
                      const WellnessScreen(tab: WellnessScreen.habitsTab))),
              _Tile(LucideIcons.calendarPlus, C.domMove,
                  l?.logPastWorkout ?? 'Past workout',
                  () => open(const LogWorkout()),
                  waiting: reviewText(c, n)),
            ]),
          ),
          Section(
            l?.logStart ?? 'Start',
            _Tiles([
              _Tile(LucideIcons.dumbbell, C.domMove,
                  l?.logWorkout ?? 'Workout', () => startWorkout(home)),
              _Tile(LucideIcons.wind, C.domMind, l?.toolBreathe ?? 'Breathe',
                  () => open(const CalmBreathing())),
              _Tile(LucideIcons.timer, C.domMind,
                  l?.focusTimerTitle ?? 'Focus timer',
                  () => open(const FocusTimerScreen())),
              _Tile(LucideIcons.clock, C.domMove,
                  l?.stopwatchTitle ?? 'Stopwatch',
                  () => open(const StopwatchScreen())),
              if (!inBed)
                _Tile(LucideIcons.bedDouble, C.domSleep,
                    l?.sleepLiveStart ?? 'Going to bed', bed),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Two to a row; one at large text, where a word no longer fits half a phone.
class _Tiles extends StatelessWidget {
  final List<Widget> tiles;
  const _Tiles(this.tiles);

  @override
  Widget build(BuildContext c) {
    final per = bigText(c) ? 1 : 2;
    return Column(children: [
      for (var i = 0; i < tiles.length; i += per) ...[
        if (i > 0) const SizedBox(height: S.x2),
        IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var j = i; j < i + per; j++) ...[
              if (j > i) const SizedBox(width: S.x2),
              Expanded(
                  child: j < tiles.length ? tiles[j] : const SizedBox.shrink()),
            ],
          ]),
        ),
      ],
    ]);
  }
}

class _Tile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final String waiting;
  final VoidCallback onTap;
  const _Tile(this.icon, this.color, this.label, this.onTap,
      {this.waiting = ''});

  @override
  Widget build(BuildContext c) {
    final p = P.of(c);
    // The card is outside the Pressable, which keeps its child's own height:
    // inside, two tiles in a row differed when one label took two lines.
    return Container(
      constraints: const BoxConstraints(minHeight: 56),
      decoration: BoxDecoration(color: p.card, borderRadius: R.rMd),
      child: Pressable(
        semanticLabel: waiting.isEmpty ? label : '$label. $waiting',
        onTap: () => Navigator.of(c).pop(onTap),
        child: Padding(
          padding: const EdgeInsets.all(S.x3),
          child: Row(children: [
          Icon(icon, size: 20, color: p.on(color)),
          const SizedBox(width: S.x3),
          Expanded(
            child: Text(label,
                style:
                    F.body.copyWith(color: p.ink, fontWeight: FontWeight.w600)),
          ),
          if (waiting.isNotEmpty) const ReviewDot(),
        ]),
        ),
      ),
    );
  }
}
