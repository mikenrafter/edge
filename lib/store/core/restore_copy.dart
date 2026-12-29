import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'numbers.dart';
import 'store_state.dart';

enum CopyAvailability { opensHere, newer, unknown }

/// An offering is only a header hint. The staged copy is judged in full later.
Future<CopyAvailability> plainCopyAvailability(
  String path, {
  bool locked = false,
}) async {
  if (locked) return CopyAvailability.unknown;
  final file = File(path);
  final reader = await file.open();
  Uint8List bytes;
  try {
    bytes = await reader.read(100);
  } finally {
    await reader.close();
  }
  if (bytes.length < 100 ||
      ascii.decode(bytes.sublist(0, 16), allowInvalid: true) !=
          'SQLite format 3\u0000') {
    return CopyAvailability.unknown;
  }
  final version = ByteData.sublistView(bytes).getUint32(60, Endian.big);
  return version > kStoreSchemaVersion
      ? CopyAvailability.newer
      : CopyAvailability.opensHere;
}

// Only the staged main file came from the backup. Never let inspection
// sidecars follow a rename or be replayed against the next staged copy.
Future<void> _clearInspectionFiles(String staged) async {
  for (final suffix in const ['-wal', '-shm', '-journal']) {
    final file = File('$staged$suffix');
    if (await file.exists()) await file.delete();
  }
}

/// No note means the live files were never touched. A durable note means
/// finish moving ALL newer siblings before installing the checked copy.
Future<void> recoverStoreCopy(String path) async {
  final staged = File('$path.restoring'), note = File('$path.restore-note');
  await _clearInspectionFiles(staged.path);
  final pending = File('${note.path}.tmp');
  if (await pending.exists()) await pending.delete();
  if (!await note.exists()) {
    if (await staged.exists()) await staged.delete();
    return;
  }
  final saved = jsonDecode(await note.readAsString());
  if (saved is! Map ||
      saved['newer'] is! String ||
      !(saved['newer'] as String).startsWith('$path.newer-')) {
    throw StateError('invalid restore note; original preserved');
  }
  if (await staged.exists()) {
    await _moveNewer(path, saved['newer'] as String, (_) async {});
    await staged.rename(path);
  } else if (!await File(path).exists()) {
    throw StateError('restore note has neither staged nor installed copy');
  }
  await note.delete();
}

Future<void> _moveNewer(
  String path,
  String newer,
  Future<void> Function(String) step,
) async {
  for (final pair in const [
    ('', 'move-main'),
    ('-wal', 'move-wal'),
    ('-shm', 'move-shm'),
    ('-journal', 'move-journal'),
  ]) {
    final file = File('$path${pair.$1}'), target = File('$newer${pair.$1}');
    if (await file.exists()) {
      if (await target.exists()) {
        throw StateError('restore destination already exists');
      }
      await file.rename(target.path);
    }
    await step(pair.$2);
  }
}

Future<void> installStoreCopy(
  String path,
  String source, {
  required Future<int> Function() freeBytes,
  required Future<StoreState?> Function(String) inspect,
  Future<void> Function(String)? afterStep,
}) async {
  final step = afterStep ?? (_) async {};
  await recoverStoreCopy(path);
  if (await freeBytes() < await File(source).length()) {
    throw StateError('not enough room for restored copy');
  }
  await step('room');
  final staged = File('$path.restoring');
  await File(source).copy(staged.path);
  final handle = await staged.open(mode: FileMode.append);
  try {
    await handle.flush();
  } finally {
    await handle.close();
  }
  await step('staged');
  if (await plainCopyAvailability(staged.path) == CopyAvailability.unknown) {
    throw StoreRefused(StoreUnknown());
  }
  try {
    final refusal = await inspect(staged.path);
    if (refusal != null) throw StoreRefused(refusal);
  } finally {
    await _clearInspectionFiles(staged.path);
  }
  await step('checked');
  final original = await File(path).open();
  int version;
  try {
    version = ByteData.sublistView(
      await original.read(100),
    ).getUint32(60, Endian.big);
  } finally {
    await original.close();
  }
  final newer = '$path.newer-$version-${DateTime.now().microsecondsSinceEpoch}';
  final note = File('$path.restore-note');
  // Recovery must never parse a note that was only partly written.
  final pending = File('${note.path}.tmp');
  await pending.writeAsString(jsonEncode({'newer': newer}), flush: true);
  await pending.rename(note.path);
  await step('note');
  if (!await staged.exists()) {
    throw StateError('checked restore copy disappeared; live file preserved');
  }
  await _moveNewer(path, newer, step);
  await staged.rename(path);
  await step('installed');
  await note.delete();
  await step('cleared');
}

/// Explicit reset only, after recovery and a successful wipe. A retry finds
/// orphan sidecars even if the previous pass already removed their main file.
Future<void> deleteSetAsideCopies(String path) async {
  final live = File(path);
  final family = RegExp(
    '^${RegExp.escape(live.path)}'
    r'\.newer-[0-9]+-[0-9]+(?:-wal|-shm|-journal)?$',
  );
  FileSystemException? failure;
  await for (final entry in live.parent.list(followLinks: false)) {
    if (entry is! File || !family.hasMatch(entry.path)) continue;
    try {
      await entry.delete();
    } on FileSystemException catch (error) {
      failure ??= error;
    }
  }
  if (failure != null) throw failure;
}
