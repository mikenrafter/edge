import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import '../store/core/open_file.dart';
import '../store/core/store_state.dart';

/// Caller holds main's commit gate if a writer is open. Initial open has no
/// writer yet. A changing external source fails closed, never quarantines it.
Future<StoreState?> inspectStoreFile(
  String path, {
  Future<void> Function(String)? afterCopy,
}) async {
  if (!await File(path).exists()) return null;
  Future<Map<String, String>> fingerprint() async {
    final result = <String, String>{};
    for (final suffix in const ['', '-wal', '-shm']) {
      final f = File('$path$suffix');
      if (await f.exists()) {
        result[suffix] = (await sha256.bind(f.openRead()).first).toString();
      }
    }
    return result;
  }

  final before = await fingerprint();
  final temp = await Directory.systemTemp.createTemp('store-preflight-');
  try {
    final staged = p.join(temp.path, 'snapshot.sqlite');
    for (final suffix in before.keys) {
      await File('$path$suffix').copy('$staged$suffix');
      await afterCopy?.call(suffix);
    }
    final after = await fingerprint();
    if (before.length != after.length ||
        before.entries.any((e) => after[e.key] != e.value)) {
      throw const StoreRefused(StoreUnknown());
    }
    final db = await openDatabase(
      staged,
      readOnly: true,
      singleInstance: false,
    );
    try {
      return await judgeDatabase(db);
    } on DatabaseException catch (error) {
      // A changed metadata layout is incompatibility, not evidence that the
      // live file is damaged. Only SQLite-proven corruption may reach salvage.
      final code = (error.getResultCode() ?? 0) & 0xff;
      if (code == 11 || code == 26) rethrow;
      return const StoreUnknown();
    } finally {
      await db.close();
    }
  } on FileSystemException {
    throw const StoreRefused(StoreUnknown());
  } finally {
    await temp.delete(recursive: true);
  }
}
