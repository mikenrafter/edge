import 'dart:async';
import 'dart:io';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'support/widget_store.dart';

class _Read extends StatefulWidget {
  const _Read(this.done);
  final Completer<void> done;
  @override
  State<_Read> createState() => _ReadState();
}
class _ReadState extends State<_Read> {
  @override
  void initState() {
    super.initState();
    unawaited(LocalDb.instance.then<void>(
      (_) => widget.done.complete(),
      onError: widget.done.completeError,
    ));
  }
  @override
  Widget build(BuildContext context) => const SizedBox();
}

void main() {
  testWidgets('a warmed fixture does not strand a widget-started store read',
      (t) async {
    late Directory root;
    await t.runAsync(() async {
      root = await Directory.systemTemp.createTemp('widget-store-');
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      await LocalDb.close();
      await databaseFactory.setDatabasesPath(root.path);
      LocalDb.dbName = 'fixture.sqlite';
      await warmWidgetStore();
    });
    final done = Completer<void>();
    await t.pumpWidget(_Read(done));
    var expired = false;
    Object? failure;
    try {
      await t.runAsync(() => done.future.timeout(const Duration(seconds: 2),
          onTimeout: () { expired = true; }));
    } catch (error) {
      failure = error;
    }
    // A failed warm-up must report cleanly, not leave a second teardown hang.
    for (var i = 0; i < 300 && !done.isCompleted; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump();
    }
    await t.runAsync(() async {
      await LocalDb.close();
      await root.delete(recursive: true);
    });
    expect(failure, isNull);
    expect(done.isCompleted, isTrue);
    expect(expired, isFalse,
        reason: 'open the configured fixture before the first widget');
  }, timeout: const Timeout(Duration(seconds: 30)));
}
