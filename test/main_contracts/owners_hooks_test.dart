import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:openstrap_edge/app_owners.dart';
import 'package:openstrap_edge/band/core/band_board.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/transaction_hooks.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test(
    'D0 buildOwners opens nothing and closes every registered lifetime',
    () async {
      final owners = buildOwners();
      var closed = false;
      final timer = Timer.periodic(const Duration(seconds: 1), (_) {});
      final stream = StreamController<void>.broadcast();
      final subscription = stream.stream.listen((_) {});
      owners.onClose(() async {
        timer.cancel();
        await subscription.cancel();
        await stream.close();
        closed = true;
      });
      await owners.close();
      expect(closed, isTrue);
      expect(timer.isActive, isFalse);
      expect(stream.hasListener, isFalse);
      expect(MainTransactionHooks.registered, isFalse);
    },
  );
  test('D0 old owner closure cannot clear replacement registration', () async {
    final first = buildOwners();
    final replacement = buildOwners();
    await first.close();
    expect(MainTransactionHooks.registered, isTrue);
    await replacement.close();
    expect(MainTransactionHooks.registered, isFalse);
  });
  test(
    'D0 stale cleanup preserves a replacement even with an unset hook',
    () async {
      final first = buildOwners();
      final replacement = buildOwners();
      bandBoard.mainAlarmOn = true;
      MainTransactionHooks.dayStored = null;
      await first.close();
      expect(bandBoard.mainAlarmOn, isTrue);
      await replacement.close();
      expect(bandBoard.mainAlarmOn, isNull);
    },
  );
  test(
    'D0 a failing closer still releases every owner and registration',
    () async {
      final owners = buildOwners();
      final closed = <int>[];
      owners.onClose(() {
        closed.add(1);
      });
      owners.onClose(() {
        closed.add(2);
        throw StateError('close failed');
      });
      owners.onClose(() {
        closed.add(3);
      });
      await expectLater(owners.close(), throwsStateError);
      expect(closed, [3, 2, 1]);
      expect(MainTransactionHooks.registered, isFalse);
      await owners.close();
      expect(closed, [3, 2, 1]);
    },
  );
  test('D0 board has exactly five selected fields', () {
    final source = File('lib/band/core/band_board.dart').readAsStringSync();
    final unit = parseString(content: source).unit;
    final board = unit.declarations.whereType<ClassDeclaration>().singleWhere(
      (c) => c.namePart.typeName.lexeme == 'BandBoard',
    );
    final fields = (board.body as BlockClassBody).members
        .whereType<FieldDeclaration>()
        .where((f) => !f.isStatic)
        .expand((f) => f.fields.variables.map((v) => v.name.lexeme))
        .toSet();
    expect(fields, {
      'line',
      'alarmTimes',
      'outputs',
      'mainAlarmOn',
      'shortcutBuzz',
    });
    expect(BandBoard.fieldNames, fields);
    final constructors = (board.body as BlockClassBody).members
        .whereType<ConstructorDeclaration>()
        .toList();
    expect(constructors.single.name?.lexeme, '_');
    final globals = unit.declarations
        .whereType<TopLevelVariableDeclaration>()
        .expand((d) => d.variables.variables);
    expect(
      globals
          .singleWhere((v) => v.name.lexeme == 'bandBoard')
          .initializer
          ?.toSource(),
      'BandBoard._()',
    );
  });
  test('D0 app and all test starts assemble before background work', () {
    final main = File('lib/main.dart').readAsStringSync();
    expect(
      main.indexOf('buildOwners()'),
      greaterThan(main.indexOf('WidgetsFlutterBinding.ensureInitialized()')),
    );
    expect(
      main.indexOf('buildOwners()'),
      lessThan(main.indexOf('FirebaseBridge.initialize')),
    );
    expect(
      File('test/flutter_test_config.dart').readAsStringSync(),
      contains('buildOwners()'),
    );
    expect(
      File('lib/sync/background_sync.dart').readAsStringSync(),
      contains('withStartupOwners('),
    );
  });
  group('D0 real transactions refuse unset hooks', () {
    setUpAll(() {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    });
    late Directory temporary;
    setUp(() async {
      temporary = await Directory.systemTemp.createTemp('d0-hooks-');
      await databaseFactory.setDatabasesPath(temporary.path);
      LocalDb.dbName = 'hooks.sqlite';
      await LocalDb.instance;
    });
    tearDown(() async {
      await LocalDb.close();
      await temporary.delete(recursive: true);
    });
    test('missing day hook stores no unjudged day', () async {
      final owners = buildOwners();
      await owners.close();
      await expectLater(
        LocalDb.putDayResult(
          dayId: '2030-01-02',
          algoVersion: 1,
          payloadJson: '{}',
          windowJson: '{}',
          source: 'test',
        ),
        throwsA(isA<MissingTransactionHook>()),
      );
      expect(await (await LocalDb.instance).query('day_result'), isEmpty);
    });
    test(
      'missing sync hook cannot advance cursor or reach ACK continuation',
      () async {
        final owners = buildOwners();
        await owners.close();
        var acknowledged = false;
        await expectLater(
          LocalDb.commitSyncBatch(
            [],
            [],
            extraCursors: {'counter_hw': '41'},
          ).then((_) {
            acknowledged = true;
          }),
          throwsA(isA<MissingTransactionHook>()),
        );
        expect(acknowledged, isFalse);
        expect(
          await (await LocalDb.instance).query(
            'sync_cursor',
            where: 'name = ?',
            whereArgs: ['counter_hw'],
          ),
          isEmpty,
        );
      },
    );
    test('throwing post-write hook rolls back actual day row', () async {
      final owners = buildOwners();
      var called = false;
      MainTransactionHooks.dayStored = (txn, day) async {
        expect((await LocalDb.dayResult(day, executor: txn))!['rhr'], 51);
        expect((await txn.query('metric_series')).single['value'], 51);
        expect((await txn.query('metric_series_version')).single['source'], 'test');
        called = true;
        throw StateError('judgment failed');
      };
      await expectLater(
        LocalDb.putDayResult(
          dayId: '2030-01-02',
          algoVersion: 1,
          payloadJson: '{}',
          windowJson: '{}',
          source: 'test',
          rhr: 51,
          series: const {'rhr': 51},
        ),
        throwsStateError,
      );
      expect(called, isTrue);
      for (final table in ['day_result', 'metric_series', 'metric_series_version']) {
        expect(await (await LocalDb.instance).query(table), isEmpty);
      }
      await owners.close();
    });
    test(
      'failing sync hook rolls back its writes and cannot reach ACK',
      () async {
        final owners = buildOwners();
        var acknowledged = false;
        MainTransactionHooks.syncCommitted = (txn) async {
          await txn.insert('sync_cursor', {
            'name': 'hook_probe',
            'value': '1',
            'updated_at': 1,
          });
          throw StateError('late readings failed');
        };
        await expectLater(
          LocalDb.commitSyncBatch(
            [],
            [],
            extraCursors: {'counter_hw': '41'},
          ).then((_) {
            acknowledged = true;
          }),
          throwsStateError,
        );
        expect(acknowledged, isFalse);
        expect(await (await LocalDb.instance).query('sync_cursor'), isEmpty);
        await owners.close();
      },
    );
    test('activity-review transaction also requires its hook', () async {
      final owners = buildOwners();
      await owners.close();
      await expectLater(
        LocalDb.applyPendingActivityReviews(),
        throwsA(isA<MissingTransactionHook>()),
      );
    });
    test('ordinary and pretend assembly register every named hook', () async {
      for (var i = 0; i < 2; i++) {
        final owners = buildOwners();
        expect(MainTransactionHooks.registered, isTrue);
        await LocalDb.putDayResult(
          dayId: '2030-01-02',
          algoVersion: 1,
          payloadJson: '{}',
          windowJson: '{}',
          source: 'test',
        );
        await owners.close();
      }
    });
  });
}
