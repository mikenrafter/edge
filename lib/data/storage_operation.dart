import 'dart:async';

final _ownerKey = Object();
Future<void> _tail = Future<void>.value();
var _pending = 0;

class _StorageOwner {
  bool active = true;
}

bool get _ownsStorage =>
    (Zone.current[_ownerKey] as _StorageOwner?)?.active ?? false;

/// Disk-heavy jobs on the main isolate must not budget the same free space.
/// Hold this through extraction, consumption and cleanup, not just the query.
/// Nested helpers may re-enter, but must be awaited, not launched in parallel.
/// Acquire before the derive latch; code already holding that latch must use
/// [tryStorageOperation] instead to avoid waiting on an import that needs it.
/// Other isolates/processes are not reserved against; write failures still
/// need their normal cleanup and storage guidance.
Future<T> withStorageOperation<T>(Future<T> Function() action) {
  if (_ownsStorage) return Future<T>.sync(action);
  final previous = _tail;
  final release = Completer<void>();
  _tail = release.future;
  _pending++;
  return (() async {
    await previous;
    final owner = _StorageOwner();
    try {
      return await runZoned(action, zoneValues: {_ownerKey: owner});
    } finally {
      // A callback outliving its job must not inherit ownership forever.
      owner.active = false;
      _pending--;
      release.complete();
    }
  })();
}

/// Opportunistic VACUUM already holds the derive latch, so it must defer
/// rather than wait behind a restore that may need the same latch.
Future<T> tryStorageOperation<T>(T busy, Future<T> Function() action) {
  if (_pending > 0 && !_ownsStorage) return Future<T>.value(busy);
  return withStorageOperation(action);
}

/// A synchronous snapshot of alarm facts. Never wait on storage to get it.
/// A strictly future schedule cannot tell us when a ring has ended.
final class StorageRingWindow {
  const StorageRingWindow({this.untilRing, this.ringing});

  final Duration? untilRing;
  final bool? ringing;

  bool _within(Duration lead) {
    final remaining = untilRing;
    return ringing == true ||
        (remaining != null && !remaining.isNegative && remaining <= lead);
  }

  bool get shouldYield => _within(const Duration(minutes: 2));
  bool get shouldRefuse => _within(const Duration(minutes: 15));

  void checkStart() {
    if (shouldRefuse) throw StorageRingRefusal();
  }
}

final class StorageRingRefusal extends StateError {
  StorageRingRefusal()
      : super('An alarm is ringing or due within 15 minutes. '
            'Try again after the alarm ends.');
}
