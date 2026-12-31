// The app's one append-only log writer, for field debugging.
//
// Bounded: rotates to a single .1 sibling at [_maxBytes] so a 24/7 headless
// process can't grow it without limit, and appends WITHOUT a per-line fsync —
// AppState routes every log line here, so `flush: true` was a full
// open→write→fsync→close flash cycle per line, around the clock. The page
// cache still lands the line on process crash; only a hard power loss can drop
// the last few lines of a diagnostics log, which is an acceptable trade.

import 'dart:io';

LogFile? _appLog;

/// Gives this isolate's log its folder. Every start calls this before anything
/// can log. A repeated call keeps the first sink, with its queue and lookup.
LogFile bindAppLog(Future<String> Function() directory) =>
    _appLog ??= LogFile(directory);

/// The log for code that may not import the platform lookup in lib/sync/.
LogFile get appLog =>
    _appLog ?? (throw StateError('bindAppLog has not run in this isolate'));

class LogFile {
  /// [_directory] runs once, at the first use of the file.
  LogFile(this._directory);

  final Future<String> Function() _directory;
  File? _file;

  static const int _maxBytes = 2 * 1024 * 1024;
  // ponytail: the size check stats the file only once every 128 writes, so the
  // log can overshoot _maxBytes by a burst's worth of lines before rotating.
  static const int _sizeCheckEvery = 128;
  int _writesSinceCheck = 0;

  // Every caller awaits the same resolution, so lines written while the
  // directory lookup is still in flight wait for it instead of being dropped.
  Future<void>? _init;

  Future<void> _ensure() => _init ??= _resolve();

  Future<void> _resolve() async {
    try {
      _file = File('${await _directory()}/openstrap_sync.log');
    } catch (_) {
      _file = null;
    }
  }

  // Writes run one at a time: append mode seeks to the end on open, so two
  // unawaited writes in flight together land at the same offset and one line
  // overwrites the other. _append never throws, so the chain never breaks.
  Future<void> _tail = Future.value();

  // ponytail: a stalled disk drops new lines past _maxPending instead of
  // queueing them forever; diagnostics only, so losing the overflow is fine.
  static const int _maxPending = 1000;
  int _pending = 0;

  Future<void> write(String line) {
    if (_pending >= _maxPending) return _tail;
    _pending++;
    return _tail = _tail.then((_) => _append(line)).whenComplete(() => _pending--);
  }

  Future<void> _append(String line) async {
    await _ensure();
    final f = _file;
    if (f == null) return;
    try {
      if (_writesSinceCheck++ % _sizeCheckEvery == 0) {
        await _rotateIfNeeded(f);
      }
      await f.writeAsString('$line\n', mode: FileMode.append);
    } catch (_) {}
  }

  /// One-file rotation: current → .1 (replacing any previous .1), and the next
  /// append recreates the live file. Keeps at most ~2×[_maxBytes] on disk.
  Future<void> _rotateIfNeeded(File f) async {
    try {
      if (!await f.exists() || await f.length() < _maxBytes) return;
      final old = File('${f.path}.1');
      if (await old.exists()) await old.delete();
      await f.rename('${f.path}.1');
    } catch (_) {}
  }

  Future<String?> path() async {
    await _ensure();
    return _file?.path;
  }

  /// Queued behind the lines already waiting, so none of them lands (or
  /// rotates the old file back in) after the clear.
  Future<void> clear() => _tail = _tail.then((_) => _clear());

  Future<void> _clear() async {
    await _ensure();
    final f = _file;
    if (f == null) return;
    try {
      await f.writeAsString('');
    } catch (_) {}
    try {
      final old = File('${f.path}.1');
      if (await old.exists()) await old.delete();
    } catch (_) {}
  }
}
