// Night recording starts by itself: who arms it, when, and what the switch is
// read from.

import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/ble/garmin_link.dart';
import 'package:openstrap_edge/ble/helio_strap_link.dart';
import 'package:openstrap_edge/ble/night_stream.dart';
import 'package:openstrap_edge/ble/polar_loop_link.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/state/app_state.dart' show armNightRecording;
import 'package:openstrap_edge/store/core/sampling.dart'
    show kGarminFamily, kHelioFamily, kPolarLoopFamily;
import 'package:openstrap_edge/ui2/profile/devices.dart'
    show syncDetailedRecording;
import 'package:path/path.dart' as p;
import 'package:sqflite_common/sqflite_logger.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

FunctionDeclaration _function(CompilationUnit unit, String name) => unit
    .declarations
    .whereType<FunctionDeclaration>()
    .singleWhere((f) => f.name.lexeme == name);

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  group('the switch', () {
    RecordingSwitch of({
      required Map<String, String> cursors,
      (String, String)? active,
      List<String>? reads,
    }) => RecordingSwitch(
      'garmin',
      getCursor: (name) async {
        reads?.add(name);
        return cursors[name];
      },
      activeWearable: () async {
        reads?.add('active');
        return active;
      },
    );
    const on = {'detailed_recording:garmin': '1'};

    test('is on for the active wearable of its own family only', () async {
      const active = ('watch', 'garmin');
      expect(await of(cursors: on, active: active).isOn('watch'), isTrue);
      expect(await of(cursors: on, active: active).isOn('other'), isFalse);
      expect(await of(cursors: on).isOn('watch'), isFalse);
      expect(
        await of(
          cursors: {'detailed_recording:helio_strap': '1'},
          active: active,
        ).isOn('watch'),
        isFalse,
      );
    });

    test('switched off, the active wearable is not looked up', () async {
      final reads = <String>[];
      final off = of(cursors: const {}, active: ('watch', 'garmin'),
          reads: reads);
      expect(await off.isOn('watch'), isFalse);
      expect(reads, ['detailed_recording:garmin']);
    });

    test('a stream runs to the end of the night, and never headless', () async {
      final reads = <String>[];
      final s = of(cursors: on, active: ('watch', 'garmin'), reads: reads);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.detached);
      expect(await s.streamUntil('watch'), isNull);
      expect(reads, isEmpty);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final now = DateTime.now();
      expect(await s.streamUntil('watch', now: now), nightEndSec(now));
      final night = DateTime(2026, 12, 4, 23);
      expect(await s.streamUntil('watch', now: night), nightEndSec(night));
      expect(await s.streamUntil('other', now: night), isNull);
    });
  });

  group('on a store', () {
    final log = <String>[];
    setUpAll(() async {
      sqfliteFfiInit();
      // ignore: experimental_member_use
      databaseFactory = SqfliteDatabaseFactoryLogger(
        databaseFactoryFfi,
        options: SqfliteLoggerOptions(
          type: SqfliteDatabaseFactoryLoggerType.all,
          log: (e) => log.add('$e'),
        ),
      );
      await LocalDb.close();
      LocalDb.dbName = 'night_arming_test.db';
      await databaseFactory.deleteDatabase(
        p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName),
      );
      for (final family in [kGarminFamily, kHelioFamily]) {
        await LocalDb.upsertDevice(id: '$family-1', adapterId: family);
      }
      await LocalDb.setCursor('detailed_recording:$kGarminFamily', '1');
      await LocalDb.setCursor('active_wearable', '$kHelioFamily-1');
      await LocalDb.instance;
    });
    tearDownAll(LocalDb.close);

    test('both links arm at once, neither waiting for the other', () async {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      log.clear();
      armNightRecording();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final switches = [
        for (final (i, line) in log.indexed)
          if (RegExp(r'detailed_recording:\w+').firstMatch(line) case final m?)
            (i, m[0]),
      ];
      expect(switches.map((s) => s.$2), [
        'detailed_recording:$kGarminFamily',
        'detailed_recording:$kHelioFamily',
      ]);
      // The watch's switch is on, so its link goes on to look up the active
      // wearable. The strap's link does not wait for that answer.
      expect(switches.last.$1 - switches.first.$1, 1, reason: log.join('\n'));
      expect(log.length, greaterThan(switches.last.$1 + 1));
    });

    test('flipping the switch syncs that wearable and no other', () async {
      (bool, bool, String) state() => (
        GarminLink.instance.fetching,
        HelioStrapLink.instance.fetching,
        PolarLoopLink.instance.lastSyncOutcome,
      );
      await LocalDb.deleteDevice('$kGarminFamily-1');
      await LocalDb.deleteDevice('$kHelioFamily-1');
      const never = 'never ran';
      expect(state(), (false, false, never));
      syncDetailedRecording(kGarminFamily);
      expect(state(), (true, false, never));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      syncDetailedRecording(kHelioFamily);
      expect(state(), (false, true, never));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      syncDetailedRecording(kPolarLoopFamily);
      expect(state(), (false, false, never));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(state().$3, isNot(never));
    });
  });

  test('a night is armed once the app runs, and on every return to it', () {
    final main = _function(
      parseString(content: File('lib/main.dart').readAsStringSync()).unit,
      'main',
    ).functionExpression.body as BlockFunctionBody;
    final calls = [for (final s in main.block.statements) s.toSource()];
    final run = calls.indexWhere((s) => s.startsWith('runApp('));
    expect(run, isNonNegative);
    expect(calls.sublist(run), contains('armNightRecording();'));

    final app = parseString(content: File('lib/app.dart').readAsStringSync())
        .unit
        .toSource();
    final resumed = app.indexOf('if (state == AppLifecycleState.resumed) {');
    expect(resumed, isNonNegative);
    expect(
      app.substring(resumed, app.indexOf('resumeDerivationRetention', resumed)),
      contains('armNightRecording();'),
    );
  });
}
