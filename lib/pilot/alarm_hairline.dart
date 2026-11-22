// Owner: AlarmHairline only paints what it is given; it owns no state. The
// events come from pilotAlarmAnnotations, the same list the editor's graph
// draws, so the card can never disagree with the editor.
import 'package:flutter/material.dart';
import '../l10n/app_localizations.dart';
import '../state/clock_format.dart' show formatClockMinute;
import '../ui2/theme.dart';
import 'alarm_pilot.dart';
import 'alarm_screen.dart' show pilotAlarmAnnotations;

class HairlineEvent {
  const HairlineEvent(this.id,this.minute,this.label,this.color);
  final String id,label;
  /// Minutes after the alarm day's midnight; may be negative or past 1440.
  final int minute;
  final Color color;
}
/// Quiet time as minutes of the day. start > end means it runs over midnight.
class HairlineQuiet {
  const HairlineQuiet(this.startMin,this.endMin);
  final int startMin,endMin;
}

// Mock-up v22/v23/hub-v8 colours: --nat, --grad, --sun, --wake, --bk, --phone,
// the snooze grey and --hr.
const _kEarly=Color(0xFF5ED3C3),_kGradual=Color(0xFFF2C94C),_kSunrise=Color(0xFFFF9F43),_kWake=Color(0xFFF5A36B),
  _kBand=Color(0xFFA8B4FF),_kPhone=Color(0xFFF78FB3),_kSnooze=Color(0xFF9AA6B8),_kWindow=Color(0xFFE77070);
Color _colorFor(String id)=>id.startsWith('snooze')?_kSnooze:switch(id){
  'early'=>_kEarly,'gradual'=>_kGradual,'sunrise'=>_kSunrise,'wake'||'expected'=>_kWake,'backup'||'backstop'=>_kBand,
  'sound'||'vibration'||'flash'=>_kPhone,'window'=>_kWindow,_=>_kSnooze};

/// Every event of [a] in time order: early wake, gradual, sunrise, wake, band
/// alarm or backstop, phone sound / vibration / flash, snoozes; for a workout
/// the window opening, the ring and its band backstop.
List<HairlineEvent> hairlineEvents(PilotAlarm a,AppLocalizations l){
  final out=<HairlineEvent>[
    for(final v in pilotAlarmAnnotations(a,l,0))
      if(v.id!='bed'&&v.id!='expected')HairlineEvent(v.id,(v.at/60).round(),v.label,_colorFor(v.id)),
    // A workout's band backstop is the owner's switch (a workout with it off has no native alarm).
    if(a.type==PilotAlarmType.workout&&a.hasNativeBackstop)HairlineEvent('backstop',a.wakeMinute,l.pilotBandBackup,_kBand),
  ];
  // List.sort is not stable: keep the annotation order for events at the same minute (wake, then its band alarm).
  final order={for(var i=0;i<out.length;i++)out[i]:i};
  out.sort((x,y){final c=x.minute.compareTo(y.minute);return c!=0?c:order[x]!.compareTo(order[y]!);});
  return out;
}

class AlarmHairline extends StatelessWidget {
  const AlarmHairline({super.key,required this.events,this.quiet});
  final List<HairlineEvent> events;
  final HairlineQuiet? quiet;
  // Mock-up hub-v8 hairEv(): the span is the first event minus 20 min to the
  // last plus 20; the labels name the first and last event.
  static const pad=20;
  @override Widget build(BuildContext context){
    if(events.isEmpty)return const SizedBox.shrink();
    final l=AppLocalizations.of(context)??lookupAppLocalizations(const Locale('en'));
    final p=P.of(context);
    final first=events.first.minute,last=events.last.minute;
    final label=F.cap.copyWith(color:const Color(0xFF7F8BA0),fontSize:10);
    return Semantics(label:l.pilotHairlineSemantics([for(final e in events)'${e.label} ${formatClockMinute(e.minute)}'].join(', ')),excludeSemantics:true,
      child:Column(key:const ValueKey('pilot-hairline'),crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        SizedBox(height:6,child:CustomPaint(painter:HairlinePainter(events:events,quiet:quiet,from:first-pad,to:last+pad,line:p.line))),
        const SizedBox(height:1),
        Row(mainAxisAlignment:MainAxisAlignment.spaceBetween,children:[Text(formatClockMinute(first),style:label),Text(formatClockMinute(last),style:label)]),
      ]));
  }
}

/// The dotted quiet segments inside [from]..[to], as (start, end) minutes
/// relative to the alarm day (the mock-up's seg(0,qe) / seg(qs,1440) / seg(qs-1440,qe)).
List<(int,int)> hairlineQuietSegments(HairlineQuiet q,int from,int to){
  final spans=<(int,int)>[];
  final end=q.startMin>q.endMin?q.endMin+1440:q.endMin;
  if(end<=q.startMin)return spans;
  for(var day=-2;day<=2;day++){
    final a=(q.startMin+day*1440).clamp(from,to),b=(end+day*1440).clamp(from,to);
    if(b>a)spans.add((a,b));
  }
  return spans;
}

class HairlinePainter extends CustomPainter {
  HairlinePainter({required this.events,required this.quiet,required this.from,required this.to,required this.line});
  final List<HairlineEvent> events;final HairlineQuiet? quiet;final int from,to;final Color line;
  @override void paint(Canvas canvas,Size size){
    final span=(to-from).toDouble();if(span<=0)return;
    double x(int minute)=>(minute-from)/span*size.width;
    // The 2 px line itself, then the quiet time dotted over it (3 on, 3 off, #3b4380).
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(0,2,size.width,2),const Radius.circular(1)),Paint()..color=line);
    if(quiet!=null){
      final dot=Paint()..color=const Color(0xFF3B4380);
      for(final (a,b) in hairlineQuietSegments(quiet!,from,to)){
        for(var d=x(a);d<x(b);d+=6)canvas.drawRect(Rect.fromLTRB(d,2,(d+3).clamp(d,x(b)),4),dot);
      }
    }
    for(final e in events){
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x(e.minute)-1,0,2,size.height),const Radius.circular(1)),Paint()..color=e.color);
    }
  }
  @override bool shouldRepaint(HairlinePainter o)=>o.events!=events||o.quiet!=quiet||o.from!=from||o.to!=to||o.line!=line;
}
