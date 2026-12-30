// The widget refresh that main.dart binds, seen from both iOS wake paths: the
// background task (full and sync-only) and the Shortcut. Real repository, real
// derive over an empty store; only the band and the widget are stand-ins.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_blue_plus_platform_interface/flutter_blue_plus_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/ble/ble_engine.dart';
import 'package:openstrap_edge/ble/ios_ble_restore.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:openstrap_edge/state/app_state.dart' show createLocalRepository;
import 'package:openstrap_edge/store/core/reset_gate.dart';
import 'package:openstrap_edge/sync/band_ownership.dart';
import 'package:openstrap_edge/sync/headless_gate.dart';
import 'package:openstrap_edge/sync/ios_bg_task.dart';
import 'package:openstrap_edge/sync/ios_shortcut_sync.dart';
import 'package:openstrap_edge/sync/paired_device.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_state_derive_harness.dart' show deriveDbSetUp, deriveDbTearDown;

const _db = 'ios_widget_refresh_test.db';

base class _AdapterOn extends FlutterBluePlusPlatform {
  @override
  Future<BmBluetoothAdapterState> getAdapterState(
    BmBluetoothAdapterStateRequest request,
  ) async => BmBluetoothAdapterState(adapterState: BmAdapterStateEnum.on);
}

class _LiveEngine extends BleEngine {
  _LiveEngine() : super(onRecord: (_, _) async {}, onState: (_) {});

  @override
  bool get isConnected => true;

  @override
  Map<String, dynamic> get offloadSnapshot => {'batches_acked': 0};
}

/// One wake path. The app holds the band in each, so no radio is used and
/// [_pulled] stands in for the drain.
typedef _Wake = Future<Object> Function(HeadlessWidgetRefresh refresh);

var _pulls = 0;
void Function()? _pulled;

Future<void> _pull() async {
  _pulls++;
  _pulled?.call();
}

Future<Object> _task(HeadlessWidgetRefresh refresh, {required bool syncOnly}) =>
    IosBgTask.run(createLocalRepository, refresh, syncOnly: syncOnly);

Future<Object> _shortcut(HeadlessWidgetRefresh refresh) async =>
    (await IosShortcutSync.run(
      'widget',
      const Duration(seconds: 30),
      createLocalRepository,
      refresh,
    )).status;

final _wakes = <(String, _Wake)>[
  ('full task', (refresh) => _task(refresh, syncOnly: false)),
  ('sync-only task', (refresh) => _task(refresh, syncOnly: true)),
  ('Shortcut', _shortcut),
];

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await deriveDbSetUp(_db);
    SharedPreferences.setMockInitialValues({
      'local_profile_json': jsonEncode({'age': 41}),
    });
    await PairedDevice.save(
      '00000000-0000-0000-0000-000000000001',
      'test',
      generation: 'gen4',
    );
    FlutterBluePlusPlatform.instance = _AdapterOn();
    HeadlessSyncGate.resetForTest();
    BandOwnership.resetForTest();
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    _pulls = 0;
    _pulled = null;
    IosBleRestore.foregroundActive = true;
    IosBgTask.foregroundPull = _pull;
    IosShortcutSync.foregroundEngine = _LiveEngine.new;
    IosShortcutSync.foregroundSync = (_) async {
      IosShortcutSync.foregroundCommitted(3);
      await _pull();
      return SyncReport(3, 1, true);
    };
  });

  tearDown(() async {
    IosBleRestore.foregroundActive = false;
    IosBgTask.foregroundPull = null;
    IosShortcutSync.foregroundEngine = null;
    IosShortcutSync.foregroundSync = null;
    DerivationEngine.debugRunning = false;
    ResetGate.resetForTest();
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await deriveDbTearDown(_db);
  });

  group('both_ios_refreshes_use_the_bound_callback', () {
    for (final (name, wake) in _wakes) {
      test('$name: a derive refreshes once, and the wake waits for it', () async {
        final seen = <LocalRepositoryImpl>[];
        final shown = Completer<void>();
        var ended = false;
        final result = wake((repository) {
          seen.add(repository);
          return shown.future;
        }).whenComplete(() => ended = true);
        while (seen.isEmpty) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        await pumpEventQueue();
        expect(ended, isFalse);
        shown.complete();
        expect(await result, name == 'Shortcut' ? 'complete' : isTrue);
        expect(seen.single.getProfileMap()!['age'], 41);
        expect(_pulls, 1);
      });

      // A task has always refreshed after a busy or failed derive; a Shortcut
      // reports 'partial' instead of showing rows it did not renew.
      for (final (what, arrange) in <(String, Future<void> Function())>[
        ('busy', () async => DerivationEngine.debugRunning = true),
        (
          'failed',
          () async => (await LocalDb.instance).execute(
            'ALTER TABLE decoded_onehz RENAME TO decoded_onehz_away',
          ),
        ),
      ]) {
        test('$name: a $what derive', () async {
          await arrange();
          var refreshed = 0;
          final result = await wake((_) async => refreshed++);
          expect(
            (result, refreshed),
            name == 'Shortcut' ? ('partial', 0) : (true, 1),
          );
        });
      }

      test('$name: a reset during the sync ends it unrefreshed', () async {
        _pulled = ResetGate.enter;
        var refreshed = 0;
        final result = await wake((_) async => refreshed++);
        expect(
          (result, refreshed),
          (name == 'Shortcut' ? 'failed' : true, 0),
        );
      });
    }

    test('a Shortcut in the open app leaves the refresh to it', () async {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      var refreshed = 0;
      expect(await _shortcut((_) async => refreshed++), 'complete');
      expect(refreshed, 0);
    });
  });

  group('headless_skip_and_done_survive_callback_failure', () {
    for (final (name, wake) in _wakes) {
      test('$name: a failed refresh frees the gate for the next wake', () async {
        for (final fail in <HeadlessWidgetRefresh>[
          (_) => throw StateError('widget'),
          (_) async => throw StateError('widget'),
        ]) {
          expect(await wake(fail), name == 'Shortcut' ? 'failed' : isTrue);
          expect(HeadlessSyncGate.busy, isFalse);
          expect(BandOwnership.owner, isNull);
        }
        var refreshed = 0;
        await wake((_) async => refreshed++);
        expect(refreshed, 1);
      });

      test('$name: other wakes skip while it refreshes', () async {
        final started = Completer<void>(), shown = Completer<void>();
        final result = wake((_) {
          started.complete();
          return shown.future;
        });
        await started.future;
        var refreshed = 0;
        for (final (other, overlap) in _wakes) {
          expect(
            await overlap((_) async => refreshed++),
            other == 'Shortcut' ? 'alreadyRunning' : isTrue,
          );
        }
        expect((_pulls, refreshed), (1, 0));
        shown.complete();
        await result;
        expect((_pulls, refreshed), (1, 0), reason: 'skipped, not queued');
        expect(HeadlessSyncGate.busy, isFalse);
      });
    }
  });
}
