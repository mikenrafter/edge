// The platform's folder for the log in ../store/core/log_file.dart.
//
// Writes to the app's external files dir on Android so it can be pulled with a
// plain `adb pull` (no run-as needed):
//   /storage/emulated/0/Android/data/wtf.openstrap.openstrap_edge/files/openstrap_sync.log

import 'dart:io';
import 'package:path_provider/path_provider.dart';

import '../store/core/log_file.dart';

class FileLog {
  /// Binds the folder lookup without running it. `buildOwners` calls this, so
  /// code that logs through [appLog] never runs before it.
  static LogFile bind() =>
      bindAppLog(() => directory(onAndroid: Platform.isAndroid));

  static Future<String> directory({required bool onAndroid}) async {
    // External storage exists only on Android; on iOS the call throws, and
    // the failed lookup would switch the log off there entirely.
    final dir = (onAndroid ? await getExternalStorageDirectory() : null) ??
        await getApplicationDocumentsDirectory();
    return dir.path;
  }

  static Future<void> write(String line) => bind().write(line);
  static Future<String?> path() => bind().path();
  static Future<void> clear() => bind().clear();
}
