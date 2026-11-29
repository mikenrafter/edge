import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/ble/ble_engine.dart';
import 'package:openstrap_edge/cleanroom/band_admission.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_protocol/openstrap_protocol.dart';

void main() {
  test('block either name and require explicit identity approval', () {
    // A cached display name can differ from the name on the advertisement.
    final admission = BandAdmission([
      ...BandAdmission.defaultBlockedKeywords,
      ' spare ',
      ' ',
    ]);
    expect(
      admission.approve('worn', ['WHOOP 5', 'My WhOoPy CuShIoN']),
      isFalse,
    );
    expect(admission.approve('other', ['SpArE band']), isFalse);
    expect(admission.approve('unnamed', [' ', '']), isFalse);
    expect(admission.allows('bench', ['Lab Band']), isFalse);
    expect(admission.approve('bench', ['Lab Band']), isTrue);
    expect(admission.allows('bench', ['Lab Band']), isTrue);
    expect(admission.allows('worn', ['Lab Band']), isFalse);
  });

  test('BLE diagnostics never request a longitudinal database handle', () async {
    // Why: HELLO and range replies can reach the shared state decoder without
    // a history drain. Reading the diagnostics itself must not open SQLite.
    // # catches: an unguarded firmware, range or backlog write in the decoder.
    final body = Uint8List(Gen5HelloInfo.semanticBodyLen);
    body[0] = 1;
    body.setRange(14, 24, 'LAB1234567'.codeUnits);
    body[91] = 50;
    body[92] = 40;
    body[93] = 1;
    final hello = Gen5HelloInfo.parse(body)!;
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    Future<int> replies({required bool diagnosticsOnly}) async {
      final engine = BleEngine(
        diagnosticsOnly: diagnosticsOnly,
        onRecord: (_, _) async {},
        onState: (_) {},
      );
      final before = LocalDb.debugHandleRequests;
      engine.debugAbsorbDecoded(Decoded('cmd_response', {'gen5_hello': hello}));
      engine.debugAbsorbDecoded(
        Decoded('cmd_response', {
          'range_oldest': now - 86400,
          'range_newest': now - 60,
          'pages_behind': {'used': 7, 'free_records': 99},
        }),
      );
      await engine.requestHistorySync();
      await Future<void>.delayed(Duration.zero);
      expect(engine.state.firmware, hello.firmwareVersion);
      expect(engine.state.dataRangeNewest, now - 60);
      return LocalDb.debugHandleRequests - before;
    }

    expect(await replies(diagnosticsOnly: false), greaterThan(0));
    expect(await replies(diagnosticsOnly: true), 0);
  });

  test(
    'the real write queue rechecks the current connection identity',
    () async {
      // A replacement link or revoked approval must stop writes after selection.
      final admission = BandAdmission(BandAdmission.defaultBlockedKeywords);
      const approved = 'AA:BB:CC:DD:EE:FF';
      const other = '11:22:33:44:55:66';
      final engine = BleEngine(
        diagnosticsOnly: true,
        admitDevice: (device) =>
            admission.allows(device.remoteId.str, ['Lab Band']),
        onRecord: (_, _) async {},
        onState: (_) {},
      );
      final writes = <Uint8List>[];
      void install(String id) {
        engine.debugInstallFakeLink(
          remoteId: id,
          armDrains: false,
          listening: true,
          onWrite: (frame) async {
            writes.add(frame);
            return true;
          },
        );
      }

      final frame = buildCommand(1, 0x1a, const [], BandProfile.gen4);
      expect(admission.approve(approved, ['Lab Band']), isTrue);
      install(approved);
      expect(await engine.debugWriteRaw(frame), isTrue);
      install(other);
      expect(await engine.debugWriteRaw(frame), isFalse);
      install(approved);
      admission.clearApproval();
      expect(await engine.debugWriteRaw(frame), isFalse);
      expect(writes, [frame]);
    },
  );
}
