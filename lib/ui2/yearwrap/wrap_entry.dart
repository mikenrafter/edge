// wrap_entry.dart: the way in to the year wrap from Home, in the last days of
// December and in January.

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../platform/prefs.dart';
import '../ui2.dart';
import 'wrap_screen.dart';
import 'wrap_year.dart';

class YearWrapCard extends StatefulWidget {
  final DateTime Function() now;
  final Future<WrapSource?> Function(YearWindow, DateTime) read;
  final Future<void> Function(BuildContext, WrapSource) open;
  final ({String Function(String) title, String Function(String) body, String watch})? labels;

  const YearWrapCard({
    super.key,
    required this.read,
    required this.open,
    required this.labels,
    this.now = DateTime.now,
  });

  @override
  State<YearWrapCard> createState() => _YearWrapCardState();
}

class _YearWrapCardState extends State<YearWrapCard> with RevisionReload {
  WrapSource? _wrap;

  /// The card comes and goes by the date, which can pass with the app away.
  late final AppLifecycleListener _life;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(onResume: reload);
    yearWrapOpened.addListener(_opened);
    reload();
  }

  @override
  void dispose() {
    _life.dispose();
    yearWrapOpened.removeListener(_opened);
    super.dispose();
  }

  @override
  Future<void> reload() async {
    final now = widget.now();
    final window = yearWindowOf(now);
    final token = beginRead(#year);
    final wrap = window == null || _watched(window)
        ? null
        : await widget.read(window, now);
    if (stillNewest(#year, token)) setState(() => _wrap = wrap);
  }

  /// A finished year leaves Home once it has been watched. Before New Year the
  /// card stays, the story still changes.
  bool _watched(YearWindow w) =>
      !w.open && Prefs.getInt(Prefs.yearWrapWatched, 0) == w.year;

  /// Here or from Profile.
  void _opened() => setState(() {});

  @override
  Widget build(BuildContext c) {
    final wrap = _wrap;
    final l = widget.labels;
    // Left open past New Year or into February, or watched while a read was
    // out: today decides, not the read.
    if (wrap == null ||
        l == null ||
        wrap.year.window != yearWindowOf(widget.now()) ||
        _watched(wrap.year.window)) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: S.x3),
      child: ActionCard(
        l.title('${wrap.year.year}'),
        l.body('${wrap.year.year}'),
        l.watch,
        LucideIcons.calendar,
        C.domHome,
        onTap: () => widget.open(c, wrap),
      ),
    );
  }
}
