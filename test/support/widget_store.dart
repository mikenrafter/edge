import 'package:openstrap_edge/data/db.dart';

/// Call after the fixture's final wipe, before rendering: setUp/setUpAll runs
/// outside FakeAsync; widget-body setup must call this inside runAsync.
/// Awaiting a file-preflight future already started by a widget from runAsync
/// can strand the fake queue that must finish that same open.
Future<void> warmWidgetStore() async {
  await LocalDb.instance;
}
