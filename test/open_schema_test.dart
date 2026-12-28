import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/open_schema.dart';
import 'package:sqflite/sqflite.dart';

class _Handle implements Database {
  final calls = <String>[];
  final fail = <String>{};
  @override
  Future<List<Map<String, Object?>>> rawQuery(String sql,
      [List<Object?>? arguments]) async {
    calls.add('query $sql');
    if (fail.contains(sql)) throw StateError(sql);
    return [];
  }

  @override
  Future<void> execute(String sql, [List<Object?>? arguments]) async {
    calls.add('execute $sql');
    if (fail.contains(sql)) throw StateError(sql);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('U11 configuration uses the explicit handle and row-returning pragmas', () async {
    final db = _Handle();
    await configureDatabase(db,
        walSizeLimitBytes: 64, busyTimeoutMs: 100, log: (_) {});
    expect(db.calls, [
      'query PRAGMA journal_mode=WAL',
      'query PRAGMA journal_size_limit=64',
      'query PRAGMA busy_timeout=100',
      'execute PRAGMA synchronous=NORMAL',
      'execute PRAGMA cache_size=-40000',
    ]);
  });

  test('U11 pragma query failures remain nonfatal and busy failure is logged', () async {
    final db = _Handle()..fail.addAll([
      'PRAGMA journal_mode=WAL',
      'PRAGMA journal_size_limit=64',
      'PRAGMA busy_timeout=100',
    ]);
    final logs = <String>[];
    await configureDatabase(db,
        walSizeLimitBytes: 64, busyTimeoutMs: 100, log: logs.add);
    expect(db.calls.last, 'execute PRAGMA cache_size=-40000');
    expect(logs.single, contains('busy_timeout not applied'));
  });

  test('U11 synchronous failure skips cache exactly as the original callback', () async {
    final db = _Handle()..fail.add('PRAGMA synchronous=NORMAL');
    await configureDatabase(db,
        walSizeLimitBytes: 64, busyTimeoutMs: 100, log: (_) {});
    expect(db.calls.last, 'execute PRAGMA synchronous=NORMAL');
  });

  test('U11 schema steps share the explicit handle and await in source order', () async {
    final db = _Handle();
    final release = Completer<void>();
    final seen = <int>[];
    final result = createSchema(db, [
      (handle) async {
        expect(identical(handle, db), isTrue);
        seen.add(1);
        await release.future;
      },
      (handle) async {
        expect(identical(handle, db), isTrue);
        seen.add(2);
      },
    ]);
    await Future<void>.delayed(Duration.zero);
    expect(seen, [1]);
    release.complete();
    await result;
    expect(seen, [1, 2]);
  });

  test('U11 a failed schema step escapes and later steps do not run', () async {
    final seen = <int>[];
    await expectLater(createSchema(_Handle(), [
      (_) async => throw StateError('schema'),
      (_) async => seen.add(2),
    ]), throwsStateError);
    expect(seen, isEmpty);
  });
}
