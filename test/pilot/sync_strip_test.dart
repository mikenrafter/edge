import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/pilot/sync_strip_policy.dart';

void main() {
  // why: m334 gives two thirds to real data and caps that part at 16 h.
  // catches: using the last two hours for every backlog, or shrinking real data.
  test('window follows backlog, caught up and compressed cases', () {
    const away=SyncStripWindow(now:100000,last:96400);
    expect(away.missing,3600); expect(away.start,89200);
    expect(away.realFraction,2/3); expect(away.compressed,false);
    const caught=SyncStripWindow(now:100000,last:100000,connected:true,reportedNewest:100000);
    expect(caught.realSeconds,7200); expect(caught.realFraction,1);
    const long=SyncStripWindow(now:200000,last:27200);
    expect(long.realSeconds,57600); expect(long.start,-30400);
    expect(long.compressed,true); expect(long.realFraction,2/3);
  });
  // why: an offline estimate cannot promise that any data exists on the band.
  // catches: treating connection alone, corrupt RTC or absent input as evidence.
  test('band label requires a usable report and durable frontier', () {
    const known=SyncStripWindow(now:100000,last:96400,connected:true,reportedNewest:99900);
    expect(known.reported,true); expect(known.label,'On your band');
    for(final w in [
      const SyncStripWindow(now:100000,last:96400,reportedNewest:99900),
      const SyncStripWindow(now:100000,last:96400,connected:true),
      const SyncStripWindow(now:100000,last:96400,connected:true,reportedNewest:96400),
      const SyncStripWindow(now:100000,last:96400,connected:true,reportedNewest:999999999),
    ]) { expect(w.reported,false); expect(w.label,'Maybe on your band'); }
    const absent=SyncStripWindow(now:100000,last:null);
    expect(absent.missing,0);expect(absent.statusLabel,'No synced records yet');
  });

  // why: m385/m401: a minute of band data must not shrink the chart, and the
  // words appear only once the band holds 5 minutes.
  // catches: the 2 h span collapsing to twice the gap (HR line gone) and the
  // label flashing for a few seconds after every sync.
  test('a short gap keeps the 2 h span; the text waits for 300 s', () {
    const short=SyncStripWindow(now:100097,last:100000,connected:true,reportedNewest:100082);
    expect(short.missing,97); expect(short.realSeconds,7200);
    expect(short.realFraction,greaterThan(.98)); expect(short.labelShown,false);
    const eightMin=SyncStripWindow(now:100500,last:100000,connected:true,reportedNewest:100484);
    expect(eightMin.reported,true); expect(eightMin.labelShown,true);
    expect(eightMin.realSeconds,7200);
    const tenMin=SyncStripWindow(now:100600,last:100000);
    expect(tenMin.labelShown,true); expect(tenMin.realFraction,closeTo(7200/7800,1e-9));
    const justUnder=SyncStripWindow(now:100299,last:100000);
    expect(justUnder.labelShown,false);
    expect(justUnder.statusLabel,'All synced');
  });
  // why: the offload commits past the last range report before the next
  // GET_DATA_RANGE, which made "Maybe on your band" blink for about a second.
  // catches: a report older than the frontier counting as no report.
  test('a range older than the frontier means caught up', () {
    const stale=SyncStripWindow(now:100010,last:100005,connected:true,reportedNewest:100001);
    expect(stale.reported,false); expect(stale.labelShown,false);
    expect(stale.missing,5); expect(stale.realFraction,greaterThan(.99));
  });
}
