// Owner: immutable sync-strip presentation, derived only from observed times.
import 'dart:math' as math;

import '../sync/sync_policy.dart' show isCorruptFutureRtc;

class SyncStripWindow {
  const SyncStripWindow({required this.now,required this.last,this.reportedNewest,this.connected=false});
  final int now;
  final int? last,reportedNewest;
  final bool connected;
  // A report older than the frontier (the offload just committed past it) says
  // the band holds nothing newer: caught up, not "unknown".
  bool get _hasRange => connected && last!=null && reportedNewest!=null &&
    !isCorruptFutureRtc(reportedNewest!,now);
  bool get reported => _hasRange && reportedNewest!>last!;
  // Any gap is drawn as band-only colour, a sliver when it is small. The text
  // waits for [labelAfterSeconds] of unsynced data (see [labelShown]).
  int get missing {
    final edge=last;
    if(edge==null||edge>=now)return 0;
    return now-edge;
  }
  static const labelAfterSeconds=300;
  bool get labelShown => last!=null && (reported?reportedNewest!-last!:missing)>=labelAfterSeconds;
  bool get compressed => missing>8*3600;
  // The phone-held span never shrinks below 2 h: a short gap keeps its heart
  // rate line and the band-only part grows with the gap on the same scale.
  int get realSeconds => missing==0?7200:compressed?16*3600:math.max(7200,missing*2);
  int get start => (last??now)-realSeconds;
  double get realFraction => missing==0?1:math.max(2/3,realSeconds/(realSeconds+missing));
  String get label => reported?'On your band':'Maybe on your band';
  String get statusLabel => last==null?'No synced records yet':labelShown?label:'All synced';
  String get backlogLabel {
    if(!reported)return 'Not synced for ${bandDuration(missing)}';
    final seconds=reportedNewest!-last!;
    return seconds>0?'${bandDuration(seconds)} still on your band':'No newer records reported';
  }
}
String bandDuration(int seconds){
  final minutes=(seconds/60).ceil();
  if(minutes<60)return '$minutes min';
  final hours=minutes~/60,rest=minutes%60;
  return rest==0?'$hours h':'$hours h $rest m';
}
