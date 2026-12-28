import 'dart:io';

import 'package:openstrap_edge/data/db.dart';
import 'package:path/path.dart' as p;

/// Call after the fixture's final wipe, before rendering: setUp/setUpAll runs
/// outside FakeAsync; widget-body setup must call this inside runAsync.
/// Awaiting a file-preflight future already started by a widget from runAsync
/// can strand the fake queue that must finish that same open.
Future<void> warmWidgetStore() async {
  await LocalDb.instance;
}

/// Open before rendering; the returned cleanup belongs in tearDownAll.
Future<Future<void> Function()> openIsolatedWidgetStore() async {
  await LocalDb.close();
  final previousName = LocalDb.dbName;
  final directory = await Directory.systemTemp.createTemp('wellness-widget-');
  LocalDb.dbName = p.join(directory.path, 'openstrap.db');
  Future<void> cleanup() async {
    try {
      await LocalDb.close();
    } finally {
      LocalDb.dbName = previousName;
      await directory.delete(recursive: true);
    }
  }

  try {
    await warmWidgetStore();
    return cleanup;
  } catch (_) {
    await cleanup();
    rethrow;
  }
}
