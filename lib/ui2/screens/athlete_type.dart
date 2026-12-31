// ATHLETE TYPE: the name, and which side each of its three axes is on. The
// rules are in lib/days/core/athlete_type.dart.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../days/core/athlete_type.dart';
import '../athlete/athlete_emblem.dart';
import '../athlete/athlete_share.dart';
import '../athlete/athlete_text.dart';
import '../ui2.dart';
import 'detail_load.dart';
import 'home_screen.dart' show go;
import 'metric_detail.dart' show detailScaffold;

/// The emblem's width here: it is the hero of the screen, about 72% of the
/// width. On a short screen (a phone on its side) the height holds it back so
/// the name still shows under it.
double athleteHeroSize(Size screen) =>
    math.min(screen.width * .72, screen.height * .6).clamp(220.0, 320.0);

class AthleteTypeScreen extends StatefulWidget {
  const AthleteTypeScreen(
      {super.key, required this.texts, required this.average, this.data});

  final AthleteTextsOf texts;

  /// The VO2max average for a stored profile, or null when it has no answer.
  final double? Function(Map<String, dynamic> profile) average;

  /// Handed in by tests; production reads it.
  final AthleteResult? data;

  @override
  State<AthleteTypeScreen> createState() => _AthleteTypeScreenState();
}

class _AthleteTypeScreenState
    extends DetailState<AthleteTypeScreen, AthleteResult> with RevisionReload {
  _AthleteTypeScreenState() : super('athlete_type');

  @override
  AthleteResult? get handed => widget.data;

  /// A derive can move a reading, and Health re-reads then too.
  @override
  void reload() {
    if (widget.data == null) load(LoadCause.background);
  }

  @override
  Future<AthleteResult> read(repo) async =>
      athleteTypeOf(await repo.getAthleteReadings(),
          average: widget.average(await repo.getProfile()));

  @override
  AthleteResult shape(AthleteResult? last) => const AthleteResult({});

  @override
  Widget detail(BuildContext c, AthleteResult? value) {
    final w = widget.texts(c);
    return detailScaffold(c, w.title, [
      if (Shown.failed(c, model.key))
        StatusCard(
          w.failedTitle,
          w.failedBody,
          fix: w.tryAgain,
          icon: LucideIcons.databaseZap,
          onFix: () => load(LoadCause.retry),
        )
      else
        detailBody(c, (r) => _body(c, w, r)),
    ], trailing: switch (value?.type) {
      final t? when !Shown.failed(c, model.key) => Pressable(
          semanticLabel: w.share,
          onTap: () => go(c, AthleteShareScreen(t, widget.texts)),
          child:
              Icon(LucideIcons.share2, size: 19, color: P.of(c).ink2),
        ),
      _ => null,
    });
  }
}

List<Widget> _body(BuildContext c, AthleteTexts w, AthleteResult r) {
  final p = P.of(c);
  final type = r.type;
  return [
    if (type == null)
      StatusCard(
        w.noneTitle,
        w.noneBody(r.measured),
        icon: LucideIcons.hourglass,
      )
    else ...[
      Padding(
        padding: const EdgeInsets.only(top: S.x6, bottom: S.x8),
        child: Center(
          child: AthleteEmblem(type,
              size: athleteHeroSize(MediaQuery.sizeOf(c)), turns: true),
        ),
      ),
      // One word: it shrinks to the width rather than break inside the name.
      FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(type.label, style: F.display.copyWith(color: p.ink)),
      ),
      const SizedBox(height: S.x2),
      Text(w.line(type),
          textAlign: TextAlign.center,
          style: F.body.copyWith(color: p.ink2)),
    ],
    Section(
      w.readings,
      Surface(
        pad: const EdgeInsets.symmetric(horizontal: S.x4),
        child: Column(children: [
          for (final a in AthleteAxis.values) ...[
            if (a != AthleteAxis.engine) Divider(color: p.line, height: 1),
            _row(w, a, r),
          ],
        ]),
      ),
    ),
    const SizedBox(height: S.x4),
    if (r.closest case final a?) ...[
      Text(
        w.closest(w.axis(a)),
        style: F.body.copyWith(color: p.ink),
      ),
      const SizedBox(height: S.x3),
    ],
    Text(w.window,
        style: F.cap.copyWith(color: p.ink3, height: 1.5)),
  ];
}

Widget _row(AthleteTexts w, AthleteAxis a, AthleteResult r) {
  final (icon, color) = switch (a) {
    AthleteAxis.engine => (LucideIcons.gauge, C.orange),
    AthleteAxis.rebound => (LucideIcons.heartPulse, C.red),
    AthleteAxis.durability => (LucideIcons.timer, C.blue),
  };
  final high = r.axes[a]?.high;
  return MetricRow(
    icon,
    color,
    w.axis(a),
    switch (high) {
      null => '',
      true => w.high,
      false => w.low,
    },
    sub: high != null ? '' : w.needs(a),
  );
}
