// Owner: stateless pieces of the alarms hub (pilot-9), sized from the v8
// mock-up's CSS (edge.research/mockups/alarm-overhaul/alarms-hub-v8.html):
// .db 76x40 control column, .r rows, .card/.group, .sec, .qbar, .link, .qline.
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../notify/buzz_sequence.dart';
import '../../ui2/scroll_quiet.dart' show QuietTap;
import '../../ui2/theme.dart';
import 'hub_policy.dart';
import '../../notify/notification_prefs.dart';

const kHubCtl = Color(0xFF1B2440), kHubCtlLine = Color(0xFF2F3D66), kHubOn = Color(0xFFDBE4FF),
    kHubDim = Color(0xFF4A5570), kHubOffCtl = Color(0xFF141A26), kHubOffLine = Color(0xFF232C3D),
    kHubAccent = Color(0xFFA8B4FF), kHubWhy = Color(0xFFD6B36A), kHubSub = Color(0xFF9AA6B8),
    kHubSec = Color(0xFF7F8BA0), kHubHair = Color(0xFF1E2636), kHubRing = Color(0xFFE8C47A),
    kHubIndigo = Color(0xFF5C5FD6);

/// The one control (.db): a fixed 76 px column, watch › phone. The arrow gap
/// is always reserved so the two icons never move. Small = the sheet's 70x34.
class HubRouteButton extends StatelessWidget {
  const HubRouteButton({super.key, required this.route, this.small = false, this.phoneIcon = LucideIcons.bell});
  final HubRoute route;
  final bool small;
  final IconData phoneIcon;
  @override Widget build(BuildContext context) {
    final off = route == HubRoute.off;
    return Container(width: small ? 70 : 76, height: small ? 34 : 40, alignment: Alignment.center,
      decoration: BoxDecoration(color: off ? kHubOffCtl : kHubCtl, borderRadius: BorderRadius.circular(11),
        border: Border.all(color: off ? kHubOffLine : kHubCtlLine)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(width: 22, child: Icon(LucideIcons.watch, size: 17, color: hubHasBand(route) ? kHubOn : kHubDim)),
        SizedBox(width: 12, child: Opacity(opacity: route == HubRoute.then ? 1 : 0,
          child: const Text('›', textAlign: TextAlign.center, style: TextStyle(color: kHubAccent, fontSize: 13)))),
        SizedBox(width: 22, child: Icon(phoneIcon, size: 17, color: hubHasPhone(route) ? kHubOn : kHubDim)),
      ]));
  }
}

/// .tabs: the mock-up's segmented control, equal cells at 11.5 px (the app's
/// SubTabs is 13 px and falls back to scrolling pills for "Notifications" on a
/// phone, which is not what v8 shows).
class HubTabs extends StatelessWidget {
  const HubTabs({super.key, required this.items, required this.index, required this.onTap, this.itemKeys});
  final List<String> items;
  final int index;
  final ValueChanged<int> onTap;
  final List<Key>? itemKeys;
  @override Widget build(BuildContext context) => Container(padding: const EdgeInsets.all(2),
    decoration: BoxDecoration(color: const Color(0xFF121824), borderRadius: BorderRadius.circular(10)),
    child: Row(children: [for (var i = 0; i < items.length; i++) ...[
      if (i > 0) const SizedBox(width: 2),
      Expanded(child: Semantics(selected: i == index, inMutuallyExclusiveGroup: true, button: true, child: QuietTap(key: itemKeys?[i], onTap: () => onTap(i), behavior: HitTestBehavior.opaque,
        child: Container(constraints: const BoxConstraints(minHeight: 40), alignment: Alignment.center, padding: const EdgeInsets.symmetric(horizontal: 2),
          decoration: BoxDecoration(color: i == index ? const Color(0xFF2B3A5C) : null, borderRadius: BorderRadius.circular(9),
            border: i == index ? Border.all(color: const Color(0xFF4A5F92)) : null),
          child: Text(items[i], maxLines: 1, overflow: TextOverflow.ellipsis, style: F.cap.copyWith(fontSize: 11.5, color: i == index ? kHubOn : const Color(0xFFC9D2E0)))))))]]));
}

/// .sec: the small group label.
class HubSection extends StatelessWidget {
  const HubSection(this.text, {super.key});
  final String text;
  @override Widget build(BuildContext context) => Padding(padding: const EdgeInsets.fromLTRB(2, 14, 2, 6),
    child: Text(text, style: F.cap.copyWith(color: kHubSec, fontSize: 11, letterSpacing: .44)));
}

/// .card (one row) and .group (rows divided by a hairline).
class HubCard extends StatelessWidget {
  const HubCard({super.key, required this.children, this.margin = 8});
  final List<Widget> children;
  final double margin;
  @override Widget build(BuildContext context) {
    final p = P.of(context);
    return Container(margin: EdgeInsets.only(bottom: margin), padding: const EdgeInsets.fromLTRB(10, 0, 8, 0),
      decoration: BoxDecoration(color: p.card, borderRadius: BorderRadius.circular(16)),
      child: Column(children: [for (var i = 0; i < children.length; i++) ...[
        if (i > 0) const Divider(height: 1, thickness: 1, color: kHubHair),
        children[i]]]));
  }
}

/// .r: icon, name, grey line, quiet line, and the route button on the right.
class HubRow extends StatelessWidget {
  const HubRow({super.key, required this.item, required this.route, required this.sub, this.quiet, this.quietKind, this.onTap, this.hairline});
  final HubItem item;
  final HubRoute route;
  final String sub;
  final String? quiet;
  final HubQuiet? quietKind;
  final VoidCallback? onTap;
  /// The v8 `.hair` under the sub line, for rows with real times.
  final Widget? hairline;
  @override Widget build(BuildContext context) {
    final p = P.of(context), off = route == HubRoute.off;
    final qc = quietKind == HubQuiet.ring ? kHubRing : quietKind == HubQuiet.wait ? kHubAccent : kHubSub;
    return ConstrainedBox(constraints: const BoxConstraints(minHeight: 56), child: Padding(padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Icon(item.icon, size: 18, color: item.color), const SizedBox(width: 10),
        Expanded(child: Opacity(opacity: off ? .5 : 1, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(item.name, style: F.body.copyWith(color: p.ink)),
          Text(off ? 'Off' : sub, style: F.cap.copyWith(color: kHubSub, fontSize: 12)),
          if (!off && hairline != null) hairline!,
          if (!off && quiet != null) Padding(padding: const EdgeInsets.only(top: 2), child: Row(children: [
            Icon(quietKind == HubQuiet.ring ? LucideIcons.bellRing : quietKind == null ? LucideIcons.info : LucideIcons.moon, size: 12, color: qc),
            const SizedBox(width: 4),
            Flexible(child: Text(quiet!, style: F.cap.copyWith(color: qc, fontSize: 11.5))),
          ])),
        ]))),
        const SizedBox(width: 10),
        Semantics(button: true, label: '${item.name}: ${hubRouteText(route)}', excludeSemantics: true, onTap: onTap,
          child: QuietTap(key: ValueKey('hub-route-button:${item.id}'), onTap: onTap, behavior: HitTestBehavior.opaque, child: HubRouteButton(route: route))),
      ])));
  }
}

/// .qbar: the quiet-hours line at the top of Reminders and Notifications.
class HubQuietBar extends StatelessWidget {
  const HubQuietBar({super.key, required this.text, required this.onTap});
  final String text;
  final VoidCallback onTap;
  @override Widget build(BuildContext context) => Padding(padding: const EdgeInsets.only(bottom: 4),
    child: QuietTap(onTap: onTap, behavior: HitTestBehavior.opaque, child: Container(constraints: const BoxConstraints(minHeight: 44), padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(color: kHubCtl, borderRadius: BorderRadius.circular(12)),
      child: Row(children: [const Icon(LucideIcons.moon, size: 16, color: Color(0xFFCFE0FF)), const SizedBox(width: 8),
        Expanded(child: Text(text, style: F.cap.copyWith(color: const Color(0xFFCFE0FF), fontSize: 12.5))),
        const Text('›', style: TextStyle(color: kHubSub))]))));
}

/// .link: an ELSEWHERE row (Meds & habits, Tracks, Breathing).
class HubLink extends StatelessWidget {
  const HubLink({super.key, required this.icon, required this.color, required this.title, required this.sub, required this.onTap});
  final IconData icon;
  final Color color;
  final String title, sub;
  final VoidCallback onTap;
  @override Widget build(BuildContext context) {
    final p = P.of(context);
    return Padding(padding: const EdgeInsets.only(bottom: 8), child: QuietTap(onTap: onTap, behavior: HitTestBehavior.opaque,
      child: Container(constraints: const BoxConstraints(minHeight: 52), padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(color: p.card, borderRadius: BorderRadius.circular(14)),
        child: Row(children: [Icon(icon, size: 18, color: color), const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(title, style: F.body.copyWith(color: p.ink)),
            Text(sub, style: F.cap.copyWith(color: kHubSub, fontSize: 12))])),
          const Text('›', style: TextStyle(color: kHubSec))]))));
  }
}

/// .rhy: the rhythm of a pattern as 84 x 8 bars. A tap is a thin bar; a held
/// buzz is as wide as it was held.
class HubRhythm extends StatelessWidget {
  const HubRhythm(this.sequence, {super.key});
  final BuzzSequence? sequence;
  @override Widget build(BuildContext context) => CustomPaint(size: const Size(84, 8), painter: _RhythmPainter(sequence));
}

class _RhythmPainter extends CustomPainter {
  _RhythmPainter(this.s);
  final BuzzSequence? s;
  @override void paint(Canvas canvas, Size size) {
    final q = s;
    if (q == null || q.offsetsMs.isEmpty) return;
    var end = 1;
    for (var i = 0; i < q.offsetsMs.length; i++) {
      final e = q.offsetsMs[i] + (q.durationsMs[i] > 0 ? q.durationsMs[i] : 120);
      if (e > end) end = e;
    }
    final paint = Paint()..color = kHubAccent;
    for (var i = 0; i < q.offsetsMs.length; i++) {
      final x = q.offsetsMs[i] / end * size.width;
      final w = ((q.durationsMs[i] > 0 ? q.durationsMs[i] : 120) / end * size.width - 2).clamp(3.0, size.width);
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, 0, w, size.height), const Radius.circular(2)), paint);
    }
  }
  @override bool shouldRepaint(_RhythmPainter old) => old.s != s;
}

/// .hrow: a labelled setting row in the How tab; [why] sits under it in amber.
class HubSettingRow extends StatelessWidget {
  const HubSettingRow({super.key, required this.icon, required this.title, required this.trailing, this.why, this.whyWarn = false, this.disabled = false, this.first = false});
  final IconData icon;
  final String title;
  final Widget trailing;
  final String? why;
  final bool disabled, first, whyWarn;
  @override Widget build(BuildContext context) {
    final p = P.of(context);
    return Container(constraints: const BoxConstraints(minHeight: 52), decoration: BoxDecoration(border: first ? null : const Border(top: BorderSide(color: Color(0xFF222B3B)))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Opacity(opacity: disabled ? .4 : 1, child: SizedBox(height: 52, child: Row(children: [
          Icon(icon, size: 18, color: kHubSub), const SizedBox(width: 10),
          Expanded(child: Text(title, style: F.body.copyWith(color: p.ink, fontWeight: FontWeight.w500, fontSize: 13.5))), trailing]))),
        if (why != null) Padding(padding: const EdgeInsets.fromLTRB(28, 0, 0, 8), child: Text(why!, style: F.cap.copyWith(color: whyWarn ? kHubWhy : kHubSub, fontSize: 12))),
      ]));
  }
}

/// .seg: a small segmented control. [onTap] null = read-only (all dimmed by
/// the row); the selected value keeps the .on look.
class HubSeg<T> extends StatelessWidget {
  const HubSeg({super.key, required this.options, required this.value, this.onTap, this.icons});
  final List<(T, String)> options;
  final T? value;
  final ValueChanged<T>? onTap;
  final Map<T, IconData>? icons;
  @override Widget build(BuildContext context) => Container(padding: const EdgeInsets.all(2),
    decoration: BoxDecoration(color: const Color(0xFF121824), borderRadius: BorderRadius.circular(9)),
    child: Row(mainAxisSize: MainAxisSize.min, children: [for (final (v, label) in options)
      QuietTap(onTap: onTap == null ? null : () => onTap!(v), behavior: HitTestBehavior.opaque, child: Container(constraints: const BoxConstraints(minHeight: 36), padding: const EdgeInsets.symmetric(horizontal: 9),
        decoration: BoxDecoration(color: v == value ? const Color(0xFF2B3A5C) : null, borderRadius: BorderRadius.circular(7)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icons?[v] != null) ...[Icon(icons![v], size: 13, color: v == value ? kHubOn : kHubSub), const SizedBox(width: 4)],
          Text(label, style: F.cap.copyWith(fontSize: 12, color: v == value ? kHubOn : kHubSub))])))]));
}

/// A tinted chip button (.pat / .feel / .lk).
class HubChip extends StatelessWidget {
  const HubChip(this.label, {super.key, required this.onTap, this.bg = const Color(0xFF232C3D), this.fg = const Color(0xFFC9D2E0), this.leading});
  final String label;
  final VoidCallback? onTap;
  final Color bg, fg;
  final Widget? leading;
  @override Widget build(BuildContext context) => QuietTap(onTap: onTap, behavior: HitTestBehavior.opaque,
    child: Container(constraints: const BoxConstraints(minHeight: 36), padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(9)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [if (leading != null) ...[leading!, const SizedBox(width: 6)],
        Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: F.cap.copyWith(color: fg, fontSize: 12.5)))])));
}

/// Tabular digits for timers.
const kHubTabular = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);

/// v8 `.hair`: a 6 px strip with the day's quiet time dotted (2 px, 3 on 3 off)
/// and one 2 px mark per time (3 px when there are six or fewer), in the row's
/// colour; a mark the alert would skip (in quiet time) is dimmed to 25 %.
class HubHairline extends StatelessWidget {
  const HubHairline({super.key, required this.times, required this.color, required this.prefs, required this.dimmed});
  final List<int> times;
  final Color color;
  final NotificationPrefs prefs;
  final bool Function(int minute) dimmed;
  @override Widget build(BuildContext context) => Padding(padding: const EdgeInsets.only(top: 5, bottom: 1),
    child: SizedBox(height: 6, width: double.infinity, child: CustomPaint(painter: _HairPainter(times, color, hubQuietSpans(prefs), [for (final t in times) dimmed(t)]))));
}

class _HairPainter extends CustomPainter {
  _HairPainter(this.times, this.color, this.quiet, this.dim);
  final List<int> times;
  final Color color;
  final List<(int, int)> quiet;
  final List<bool> dim;
  @override void paint(Canvas canvas, Size size) {
    final q = Paint()..color = const Color(0xFF3B4380);
    for (final (a, b) in quiet) {
      final x0 = a / 1440 * size.width, x1 = b / 1440 * size.width;
      for (var x = x0; x < x1; x += 6) { canvas.drawRect(Rect.fromLTRB(x, 2, (x + 3).clamp(x0, x1), 4), q); }
    }
    final w = times.length <= 6 ? 3.0 : 2.0;
    for (var i = 0; i < times.length; i++) {
      final x = times[i] / 1440 * size.width;
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, 0, w, size.height), const Radius.circular(1)),
        Paint()..color = dim[i] ? color.withValues(alpha: .25) : color);
    }
  }
  @override bool shouldRepaint(_HairPainter o) => o.times != times || o.color != color || o.quiet != quiet || o.dim != dim;
}

/// v8 `.fab`: 56 px, radius 16, #5c5fd6, with a soft shadow. Drawn with a
/// BoxShadow, not Material elevation: the elevation shadow rendered as a hard
/// dark square around the button.
class HubFab extends StatelessWidget {
  const HubFab({super.key, required this.icon, required this.tooltip, required this.onTap});
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  @override Widget build(BuildContext context) => Semantics(button: true, label: tooltip, excludeSemantics: true, onTap: onTap,
    child: QuietTap(onTap: onTap, behavior: HitTestBehavior.opaque, child: Container(width: 56, height: 56, alignment: Alignment.center,
      decoration: BoxDecoration(color: kHubIndigo, borderRadius: BorderRadius.circular(16),
        boxShadow: const [BoxShadow(color: Color(0x88000000), blurRadius: 12, offset: Offset(0, 4))]),
      child: Icon(icon, size: 24, color: Colors.white))));
}
