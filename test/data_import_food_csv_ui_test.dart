// Data › Import carries "Import a food log (CSV)", and its result comes back
// through the same report card as "Import a file".
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/widget_store.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/platform/prefs.dart';
import 'package:openstrap_edge/theme/theme_controller.dart';
import 'package:openstrap_edge/ui2/profile/data.dart';
import 'package:openstrap_edge/ui2/ui2.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.root);
  final String root;
  @override
  Future<String?> getTemporaryPath() async => root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
  @override
  Future<String?> getApplicationDocumentsPath() async => root;
}

/// Hands back one CSV, in memory, the way the row asks for it (withData).
class _Picker extends FilePicker {
  _Picker(this.name, this.text, this.path);
  final String name, text, path;
  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    final bytes = utf8.encode(text);
    return FilePickerResult(
        [PlatformFile(name: name, size: bytes.length, bytes: bytes, path: path)]);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.ensureLoaded();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    root = await Directory.systemTemp.createTemp('food_csv_ui_');
    PathProviderPlatform.instance = _FakePathProvider(root.path);
    LocalDb.dbName = 'openstrap_food_csv_ui_test.db';
    await databaseFactory.deleteDatabase(
        p.join(await databaseFactory.getDatabasesPath(), LocalDb.dbName));
    await warmWidgetStore();
  });
  tearDownAll(LocalDb.close);

  testWidgets('the Import page imports a food log and reports it like a file',
      (t) async {
    t.view.physicalSize = const Size(1170, 8000);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    // The copy the android picker leaves in the cache.
    final copy = File(p.join(root.path, 'file_picker', '1', 'mynetdiary.csv'))
      ..createSync(recursive: true);
    FilePicker.platform = _Picker(
        'mynetdiary.csv',
        'Date,Meal,Name,Calories\n'
            '2026-03-05,Lunch,Apple,95\n'
            '2026-03-05,Lunch,,100\n',
        copy.path);
    final app = AppState.forTesting();
    addTearDown(app.dispose);
    await t.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AppState>.value(value: app),
        ChangeNotifierProvider<ThemeController>(
          create: (_) =>
              ThemeController.seed(AppThemeChoice.light, Brightness.light),
        ),
      ],
      child: MaterialApp(
        theme: buildTheme(Brightness.light),
        home: const DataScreen(section: DataSection.import),
      ),
    ));
    await t.pumpAndSettle();

    expect(find.text('Import a food log (CSV)'), findsOneWidget);
    await t.runAsync(() async {
      final imported = Completer<void>();
      void afterImport() {
        if (!imported.isCompleted) imported.complete();
      }
      app.insightsRevision.addListener(afterImport);
      addTearDown(() => app.insightsRevision.removeListener(afterImport));
      await t.tap(find.text('Import a food log (CSV)'));
      // Trigger and completion share real async; only rendering uses fake time.
      await imported.future.timeout(const Duration(seconds: 30),
          onTimeout: () => throw TimeoutException(
              'Food CSV import did not publish its post-commit revision'));
    });
    await t.pump();
    await t.pumpAndSettle();

    expect(find.text('mynetdiary.csv'), findsOneWidget);
    expect(copy.existsSync(), isFalse);
    expect(find.textContaining('1 entry added'), findsWidgets);
    expect(find.textContaining('row 3: no food name'), findsOneWidget);
    final rows = await t.runAsync(
        () async => (await LocalDb.instance).query('food_entry'));
    expect(rows!.single['label'], 'Apple');
  });
}
