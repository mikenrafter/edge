part of 'backup_extras.dart';

enum SoundStatus { included, omitted, unavailable, corrupt, legacy }

// File names are opaque identifiers, never paths. Reserve dot-prefixed names
// for private staging. Eight selections bound a restore to 128 MiB in total.
const _soundLimit = 16 * 1024 * 1024;
const _chunkSize = 64 * 1024;
final _soundName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,119}$');
final _digestText = RegExp(r'^[0-9a-f]{64}$');

Future<FileSystemEntityType> _type(String path) =>
    FileSystemEntity.type(path, followLinks: false);

Future<String> _digest(String path, int size) => Isolate.run(() async {
  final hash = await sha256.bind(File(path).openRead(0, size)).single;
  return hash.toString();
});

// This manifest-only entry can never be a portable identifier or a preference.
String _unavailableId(String key) => '.unavailable:$key';

// RandomAccessFile.flush covers the bytes. Persist the directory entry separately before
// switching the selection, including on a retry that finds the renamed file.
// dart:io refuses to open directories as files. Keep the blocking POSIX calls
// off the caller's isolate and pass only the owner's directory to libc.
Future<void> _syncDirectory(String path) => Isolate.run(() {
  final libc = ffi.DynamicLibrary.process();
  final allocate = libc
      .lookupFunction<
        ffi.Pointer<ffi.Uint8> Function(ffi.Size),
        ffi.Pointer<ffi.Uint8> Function(int)
      >('malloc');
  final release = libc
      .lookupFunction<
        ffi.Void Function(ffi.Pointer<ffi.Uint8>),
        void Function(ffi.Pointer<ffi.Uint8>)
      >('free');
  final open = libc
      .lookupFunction<
        ffi.Int Function(ffi.Pointer<ffi.Uint8>, ffi.Int),
        int Function(ffi.Pointer<ffi.Uint8>, int)
      >('open');
  final sync = libc
      .lookupFunction<ffi.Int Function(ffi.Int), int Function(int)>('fsync');
  final close = libc
      .lookupFunction<ffi.Int Function(ffi.Int), int Function(int)>('close');
  final bytes = utf8.encode(path);
  final buffer = allocate(bytes.length + 1);
  if (buffer == ffi.nullptr) throw const FileSystemException();
  try {
    buffer.asTypedList(bytes.length).setAll(0, bytes);
    buffer[bytes.length] = 0;
    final fd = open(buffer, 0); // O_RDONLY
    if (fd < 0) throw const FileSystemException();
    try {
      if (sync(fd) != 0) throw const FileSystemException();
    } finally {
      close(fd);
    }
  } finally {
    release(buffer);
  }
});

/// The owner supplies its private directory and D6 file selections. The
/// backup can never supply a folder, a new setting or a destination path.
final class SoundFiles {
  SoundFiles(this.directory, Iterable<StoredSetting<String>> settings) {
    for (final field in settings) {
      if (!field.pointsAtFile ||
          !field.kind.travels ||
          !_backedUp(field.key) ||
          _fields.containsKey(field.key) ||
          _fields.length >= 8 ||
          (expectedPrefType(field.key) != null &&
              declaredSettings[field.key]?.field != field)) {
        throw ArgumentError('Expected a distinct portable file selection');
      }
      _fields[field.key] = field;
    }
  }

  final Directory directory;
  final _fields = <String, StoredSetting<String>>{};
  void Function(String step)? debugAfterWrite;

  Future<int> selectedBytes() => _selectedSoundBytes(this);

  String? _name(String key, Object? raw) {
    if (raw is! String) return null;
    try {
      final id = _fields[key]?.decode(raw);
      return id != null && _soundName.hasMatch(id) ? id : null;
    } on FormatException {
      return null;
    }
  }

  File _file(String name) => File('${directory.path}/$name');

  Future<void> _checkDirectory() async {
    // The OS may alias an ancestor of the app's own private directory.
    if (await _type(directory.path) != FileSystemEntityType.directory) {
      throw const FileSystemException('Unavailable sound directory');
    }
  }

  Future<int?> _length(String name) async {
    if (!_soundName.hasMatch(name)) return null;
    try {
      await _checkDirectory();
      final file = _file(name);
      if (await _type(file.path) != FileSystemEntityType.file) return null;
      final size = await file.length();
      return size > 0 && size <= _soundLimit ? size : null;
    } on FileSystemException {
      return null;
    }
  }

  // Use the exact selections written to backup_prefs, even if a preference
  // changes while files are being read. Each shared sound travels once.
  Future<void> _export(Transaction tx, Set<String> names, bool include) async {
    await tx.execute(
      'CREATE TABLE backup_sounds (name TEXT PRIMARY KEY, '
      'version INTEGER NOT NULL, state TEXT NOT NULL, bytes INTEGER, digest TEXT)',
    );
    await tx.execute(
      'CREATE TABLE backup_sound_chunks (name TEXT NOT NULL, '
      'seq INTEGER NOT NULL, data BLOB NOT NULL, PRIMARY KEY(name, seq))',
    );
    for (final name in names) {
      final size = await _length(name);
      String? digest;
      if (include && size != null) {
        try {
          digest = await _copy(tx, name, size);
        } on FileSystemException {
          // Do not publish a partial payload, or expose a path in an error.
          await tx.delete(
            'backup_sound_chunks',
            where: 'name = ?',
            whereArgs: [name],
          );
        }
      }
      await tx.insert('backup_sounds', {
        'name': name,
        'version': 1,
        'bytes': size,
        'digest': digest,
        'state': !include
            ? 'omitted'
            : digest == null
            ? 'unavailable'
            : 'included',
      });
    }
  }

  Future<String> _copy(Transaction tx, String name, int size) async {
    final file = _file(name);
    final before = await file.stat();
    final digest = await _digest(file.path, size);
    final reader = await file.open();
    try {
      for (var pos = 0; pos < size; pos += _chunkSize) {
        final length = min(_chunkSize, size - pos);
        final chunk = await reader.read(length);
        if (chunk.length != length) throw const FileSystemException();
        await tx.insert('backup_sound_chunks', {
          'name': name,
          'seq': pos ~/ _chunkSize,
          'data': chunk,
        });
      }
      if (await _length(name) != size ||
          (await file.stat()).modified != before.modified) {
        throw const FileSystemException();
      }
      return digest;
    } finally {
      await reader.close();
    }
  }

  // The caller holds the storage reservation. Only this owner can use this
  // staging name. A process stop can leave it behind before publication.
  Future<File> _prepare() async {
    await _checkDirectory();
    final stage = _file('.openstrap-sound.part');
    final type = await _type(stage.path);
    if (type == FileSystemEntityType.file) {
      await stage.delete();
    } else if (type != FileSystemEntityType.notFound) {
      throw const FileSystemException();
    }
    return stage;
  }

  Future<({String name, bool reuse})> _destination(
    String name,
    int size,
    String digest,
  ) async {
    // Deterministic alternatives let a restart find a file already published
    // just before the selection write. Never replace a different local sound.
    final dot = name.lastIndexOf('.');
    final suffix = dot > 0 && name.length - dot <= 10
        ? name.substring(dot)
        : '';
    for (var i = 0; i < 16; i++) {
      final id = i == 0 ? name : 'sound-$digest-$i$suffix';
      final path = _file(id).path;
      final kind = await _type(path);
      if (kind == FileSystemEntityType.notFound) {
        return (name: id, reuse: false);
      }
      if (kind != FileSystemEntityType.file) throw const FileSystemException();
      if (await _length(id) == size && await _digest(path, size) == digest) {
        return (name: id, reuse: true);
      }
    }
    throw const FileSystemException();
  }

  Future<String> _publish(
    Database src,
    String name,
    int size,
    String digest,
  ) async {
    final stage = await _prepare();
    final dest = await _destination(name, size, digest);
    if (dest.reuse) {
      await _syncDirectory(directory.path);
      return dest.name;
    }
    await stage.create(exclusive: true);
    try {
      debugAfterWrite?.call('create');
      final handle = await stage.open(mode: FileMode.writeOnly);
      try {
        for (var pos = 0; pos < size; pos += _chunkSize) {
          // Bound the BLOB inside SQLite, before crossing the platform channel.
          final rows = await src.rawQuery(
            "SELECT CASE WHEN typeof(data)='blob' AND length(data)=? "
            "THEN data END AS payload FROM backup_sound_chunks "
            "WHERE name COLLATE BINARY=? AND typeof(seq)='integer' AND seq=? LIMIT 2",
            [min(_chunkSize, size - pos), name, pos ~/ _chunkSize],
          );
          final bytes = rows.length == 1 ? rows.single['payload'] : null;
          if (bytes is! Uint8List) throw const FormatException();
          await handle.writeFrom(bytes);
          debugAfterWrite?.call('chunk');
        }
        await handle.flush();
        debugAfterWrite?.call('flush');
      } finally {
        await handle.close();
      }
      if (await _type(stage.path) != FileSystemEntityType.file ||
          await stage.length() != size ||
          await _digest(stage.path, size) != digest) {
        throw const FormatException();
      }
      final path = _file(dest.name).path;
      if (await _type(path) != FileSystemEntityType.notFound) {
        throw const FileSystemException();
      }
      await stage.rename(path);
      debugAfterWrite?.call('publish');
      await _syncDirectory(directory.path);
      return dest.name;
    } finally {
      if (await _type(stage.path) == FileSystemEntityType.file) {
        await stage.delete();
      }
    }
  }
}

typedef _SoundResult = ({SoundStatus status, String? name});

/// A single settings restore owns this reader. Source SQL uses the caller's
/// read-only handle. Only a winning, non-erased selection may publish a file.
final class _SoundRestore {
  _SoundRestore(this.files, this.src, this.receipt);

  final SoundFiles files;
  final Database src;
  final RestoreProgress receipt;
  final _duplicates = <String>{};
  bool _manifest = false, _chunks = false;

  Future<void> inspect(
    List<Map<String, Object?>> prefs,
    Future<bool> Function(String) mayReport,
  ) async {
    final seen = <String>{};
    for (final row in prefs) {
      final key = row['key'];
      if (key is String && files._fields.containsKey(key) && !seen.add(key)) {
        _duplicates.add(key);
      }
    }
    _manifest = await _hasTable(src, 'backup_sounds');
    _chunks = await _hasTable(src, 'backup_sound_chunks');
    if (!_manifest) return;
    receipt._filesOmitted ??= false;
    // An invalid selection has no restorable preference. The only permissible
    // use of its reserved manifest entry is reporting the affected key.
    for (final key in files._fields.keys.where((key) => !seen.contains(key))) {
      final Map<String, Object?>? row;
      try {
        row = await _metadata(_unavailableId(key));
      } on DatabaseException {
        // An incompatible manifest cannot establish a missing selection.
        continue;
      }
      final omitted = receipt._filesOmitted == true;
      if (row == null ||
          row['version'] != 1 ||
          row['bytes'] != null ||
          row['absent'] != 1 ||
          row['state'] != (omitted ? 'omitted' : 'unavailable') ||
          !await mayReport(key)) {
        continue;
      }
      receipt._sounds[key] = omitted
          ? SoundStatus.omitted
          : SoundStatus.unavailable;
      if (!omitted) receipt._missing.add(key);
    }
  }

  Future<Map<String, Object?>?> _metadata(String name) async {
    final rows = await src.rawQuery(
      "SELECT CASE WHEN typeof(version)='integer' THEN version END AS version, "
      "CASE WHEN typeof(bytes) IN ('integer','null') THEN bytes ELSE -1 END AS bytes, "
      "CASE WHEN typeof(state)='text' AND length(CAST(state AS BLOB))<=11 THEN state END AS state, "
      "CASE WHEN typeof(digest)='text' AND length(CAST(digest AS BLOB))=64 THEN digest END AS digest, "
      'digest IS NULL AS absent '
      'FROM backup_sounds WHERE name COLLATE BINARY=? LIMIT 2',
      [name],
    );
    return rows.length == 1 ? rows.single : null;
  }

  // Bind the exception to the unchanged local choice and this exact incoming
  // sound. Store no filenames or preference values in the completion marker.
  String _token(String key, String name, String local, String digest) {
    final data = jsonEncode([receipt.snapshotMs, key, name, local, digest]);
    return sha256.convert(utf8.encode(data)).toString();
  }

  Future<Map<String, Object?>?> retryMetadata(
    String key,
    Object? raw,
    Object? local,
  ) async {
    final marker = receipt.previousSettingsMarker;
    if (marker == null ||
        !marker.startsWith('1:') ||
        local is! String ||
        !_manifest ||
        !_chunks ||
        receipt._filesOmitted == true ||
        _duplicates.contains(key)) {
      return null;
    }
    final name = files._name(key, raw);
    if (name == null) return null;
    try {
      final row = await _metadata(name);
      if (row == null) return null;
      final digest = row['digest'];
      if (row['state'] != 'included' ||
          digest is! String ||
          !marker.split(':').contains(_token(key, name, local, digest))) {
        return null;
      }
      return row;
    } on DatabaseException {
      return null;
    }
  }

  Future<String?> resolve(
    String key,
    Object? raw,
    Object? local,
    Map<String, Object?>? retry,
  ) async {
    if (receipt._sounds.containsKey(key)) return null;
    final field = files._fields[key]!;
    final name = files._name(key, raw);
    _SoundResult result = (status: SoundStatus.corrupt, name: null);
    if (name != null && !_duplicates.contains(key)) {
      try {
        result = await _read(key, name, local, retry);
      } on FormatException {
        // A bad file must not abort the other settings.
      } on DatabaseException {
        // Incompatible backup-only columns are corrupt, never an opt-out.
      }
    }
    receipt._sounds[key] = result.status;
    if (result.status == SoundStatus.omitted) {
      receipt._filesOmitted = true;
    } else if (result.name == null) {
      receipt._missing.add(key);
    }
    return result.name == null ? null : field.encode(result.name!);
  }

  Future<_SoundResult> _read(
    String key,
    String name,
    Object? local,
    Map<String, Object?>? retry,
  ) async {
    if (receipt._filesOmitted == true) {
      return (status: SoundStatus.omitted, name: null);
    }
    if (!_manifest && !_chunks) {
      return (
        status: SoundStatus.legacy,
        name: await files._length(name) == null ? null : name,
      );
    }
    if (!_manifest || !_chunks) throw const FormatException();
    final row = retry ?? await _metadata(name);
    if (row == null) throw const FormatException();
    final size = row['bytes'];
    if (row['version'] is! int ||
        row['version'] != 1 ||
        size != null && (size is! int || size < 1 || size > _soundLimit)) {
      throw const FormatException();
    }
    final count = (await src.rawQuery(
      'SELECT count(*) AS n FROM backup_sound_chunks WHERE name COLLATE BINARY=?',
      [name],
    )).single['n'];
    if (row['absent'] == 1 && count == 0) {
      if (row['state'] == 'omitted') {
        return (status: SoundStatus.omitted, name: null);
      }
      if (row['state'] == 'unavailable') {
        return (
          status: SoundStatus.unavailable,
          name: await files._length(name) == null ? null : name,
        );
      }
    }
    final digest = row['digest'];
    if (row['state'] != 'included' ||
        size is! int ||
        digest is! String ||
        !_digestText.hasMatch(digest) ||
        count != (size + _chunkSize - 1) ~/ _chunkSize) {
      throw const FormatException();
    }
    try {
      return (
        status: SoundStatus.included,
        name: await files._publish(src, name, size, digest),
      );
    } on FileSystemException {
      if (local is String) {
        receipt._retrySounds.add(_token(key, name, local, digest));
      }
      return (status: SoundStatus.unavailable, name: null);
    }
  }
}
