import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:openstrap_edge/compute/derive_prepare.dart';
import 'package:openstrap_edge/compute/substrate.dart';
import 'package:openstrap_edge/data/activity_store.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/sleep_editor.dart';
import 'package:openstrap_edge/models/activity_suggestion.dart';
import 'support/sleep_block_fixture.dart';

// Fixed UTC instants; command pins TZ=UTC for the calendar staging policy.
const _day='2026-10-26';
final _mid=DateTime.utc(2026,10,26).millisecondsSinceEpoch ~/ 1000;
int _h(double h)=>_mid+(h*3600).round();
Substrate _signals() {
  final ts=<int>[],hr=<int>[];
  final ax=<double>[],ay=<double>[],az=<double>[];
  for(var t=_h(-2);t<_h(8);t++) {
    final asleep=(t>=_h(-1)&&t<_h(3.7))||(t>=_h(4)&&t<_h(6.5));
    ts.add(t);hr.add(asleep?52+t%7:80+(t~/60)%20+t%3);
    ax.add(asleep?0:.3*math.sin(t*.21));
    ay.add(asleep?0:.2*math.cos(t*.13));
    az.add(asleep?1:1+.05*math.sin(t*.07));
  }
  return Substrate(tsSec:ts,hr:hr,rrTsMs:const [],rrMs:const [],ax:ax,ay:ay,az:az,
    spo2Red:List.filled(ts.length,1),spo2Ir:List.filled(ts.length,1),
    skinTemp:List.filled(ts.length,3000),skinContact:List.filled(ts.length,1),deviceFamily:'gen4');
}
Future<String> _snapshot(Database db) async => jsonEncode({
  for(final table in ['sleep_block','sleep_override','sleep_nap','wake_confirmation',
    'sleep_edit_job','activity_suggestions','activity_review_days','activity_review_meta','sync_cursor','input_revision'])
    table:await db.query(table),
});
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Database db;
  setUpAll(() {sqfliteFfiInit();databaseFactory=databaseFactoryFfi;});
  setUp(() async {
    db=await databaseFactory.openDatabase(inMemoryDatabasePath);
    await LocalDb.repairOpenSchemaForTest(db);
    await db.update('activity_review_meta',{'activated_at':_h(-24)});
  });
  tearDown(()=>db.close());
  // why: pilot 11 needs proof that an approved union reopens a confirmed main.
  // # catches: stale cutoff surviving merge, nap-only job routing, or partial
  // refusal writes; also detects staging only the old main after projection.
  // # reaches: corroborated 03:45 wake, existing 06:00 nap and extending it
  // to 06:30 with a 15-minute gap to the confirmed main.
  test('confirmation -> refused short-gap nap -> authorized durable union -> full staging',() async {
    final sub=_signals(),cut=_h(3.75),onset=_h(-1),end=_h(6.5);
    await db.insert('wake_confirmation',{'day_id':_day,'at_sec':cut,'basis':'movement','created_at':cut});
    final confirmation=(await db.query('wake_confirmation')).single['at_sec'] as int;
    final auto=prepareSleepSessionCandidateHeavy(sub,targetDay:_day,confirmedWakeSec:confirmation);
    expect(auto.sleepOffsetSec,cut,reason:'unmerged auto sleep retains its first confirmed wake cutoff');
    await seedDay(db,_day,window:{'onset_ms':onset*1000,'offset_ms':cut*1000});
    // An existing accepted nap must become merged, rather than vanish from audit.
    final store=ActivityStore(db);
    final suggestion=(await store.reconcile(ActivityKind.nap,[{
      'start':_h(4),'end':end,'duration_min':150,'in_bed_min':150,'confidence':.9,
    }])).single;
    await db.insert('sleep_block',blockRow('nap',day:_day,start:_h(6),end:_h(6.5),source:'confirmed'));
    final before=await _snapshot(db);
    SleepMergeProposal? proposal;
    try {await store.confirm(suggestion,startTs:suggestion.startTs,endTs:suggestion.endTs);}
    on SleepMergeRequiredException catch(e) {proposal=e.proposal;}
    expect(proposal,isA<SleepMergeProposal>(),reason:'a 15-minute gap requires explicit approval');
    expect(await _snapshot(db),before,reason:'refusal must write nothing');
    expect((proposal!.startTs,proposal!.endTs),(onset,end));
    await store.confirm(suggestion,startTs:suggestion.startTs,endTs:suggestion.endTs,
      merge:proposal!.authorization);
    final ov=(await db.query('sleep_override',where:'day_id = ?',whereArgs:[_day])).single;
    expect((ov['onset_ts'],ov['offset_ts'],ov['source'],ov['payload_json']),
      (onset,end,'manual',null));
    final absorbed=(await db.query('sleep_block',where:'id = ?',whereArgs:['nap'])).single;
    expect(absorbed['state'],'merged');
    final survivor=(await db.query('sleep_block',where:"kind='main' AND state='live'")).single;
    expect(absorbed['merged_into'],survivor['id']);
    expect(await db.query('wake_confirmation'),isEmpty);
    final job=(await db.query('sleep_edit_job',where:'day_id = ?',whereArgs:[_day])).single;
    expect((job['revision'],job['applied_revision'],job['phase']),(1,0,'queued'));
    final merged=prepareSleepSessionCandidateHeavy(sub,targetDay:_day,
      override:SleepWindowOverride(dayId:_day,onsetSec:ov['onset_ts'] as int,
        offsetSec:ov['offset_ts'] as int,source:ov['source'] as String),
      confirmedWakeSec:confirmation); // Even stale RAM evidence cannot beat an explicit override.
    expect((merged.sleepOnsetSec,merged.sleepOffsetSec),(onset,end));
    expect(merged.hypnoStages.length,end-onset);
    expect(merged.sleepJson['tst_sec'],greaterThan(auto.sleepJson['tst_sec'] as num),
      reason:'measured later sleep adds TST; the elapsed gap is not assumed asleep');
    expect(merged.hypnoStages.skip(cut-onset),contains(anyOf('L','D','R','light','deep','rem')));
  });
}
