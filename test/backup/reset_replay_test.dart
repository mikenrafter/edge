import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart';
import 'package:openstrap_edge/days/core/profile.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/models.dart';
import 'package:openstrap_edge/data/day_label.dart';

import 'backup_support.dart';

String v12(int counter, int ts, int hr) {
  final b = Uint8List(88);
  final d = ByteData.sublistView(b);
  b[0] = 0x2F;
  b[1] = 12;
  d.setUint32(3, counter, Endian.little);
  d.setUint32(7, ts, Endian.little);
  d.setUint16(11, 0x0102, Endian.little);
  b[17] = hr;
  d.setFloat32(44, 1.0, Endian.little);
  return b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
}

void main() {
  late BackupEnv env;
  setUpAll(() async {
    env = await BackupEnv.create('reset_replay.sqlite');
  });
  setUp(() => env.wipe());
  tearDownAll(() => env.dispose());

  const t0 = 1751000000;
  Future<List<Object?>> hr() async => [
    for (final r in await (await LocalDb.instance).query(
      'decoded_onehz',
      columns: ['hr'],
      orderBy: 'rec_ts',
    ))
      r['hr'],
  ];

  Future<void> seed() async {
    for (var i = 0; i < 3; i++) {
      await LocalDb.archiveRawRecord(
        ArchiveRecord(
          counter: 900000 + i,
          hex: v12(900000 + i, t0 + i, 60 + i),
          packetType: 0x2F,
          capturedAt: 1751000100000,
          reason: 'undecodable_rec_v12',
        ),
      );
    }
    expect(await LocalDb.redriveArchiveOnce(), 3);
    expect(await LocalDb.redriveArchiveOnce(), 0); // one-shot is done
    expect(await hr(), [60, 61, 62]);
  }

  test('a heavy derive cannot recreate deleted samples or days', () async {
    await seed();
    await LocalDb.wipeAll();
    expect(await hr(), isEmpty);
    await LocalDb.close();
    final days = await DerivationEngine().run(const Profile(), heavy: true);
    expect(await hr(), isEmpty);
    expect(days, 0);
    final db = await LocalDb.instance;
    expect(await db.query('decoded_rr'), isEmpty);
    expect(await db.query('day_result'), isEmpty);
  });

  test('reset cannot replay a day whose exclusion it clears', () async {
    await seed();
    final day = DateTime.fromMillisecondsSinceEpoch(t0 * 1000);
    await LocalDb.deleteDays({dayLabelOf(day)});
    expect(await hr(), isEmpty);
    await LocalDb.wipeAll();
    expect(await LocalDb.redriveArchiveOnce(), 0);
    expect(await hr(), isEmpty);
  });
}
