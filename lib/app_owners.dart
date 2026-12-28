// The composition root owns lifetimes. It opens no storage and starts no work.
import 'dart:async';
import 'store/store_gate.dart';
import 'band/core/band_board.dart';
import 'data/transaction_hooks.dart';
import 'days/core/transaction_hooks.dart' as core;

final class AppOwners {
  AppOwners._();
  final store = StoreGate();
  final _closers = <FutureOr<void> Function()>[];
  bool _closed = false;
  int _startupBorrowers = 0;
  bool _temporaryStartup = false;

  /// Register cleanup at construction, so every later owner joins teardown.
  void onClose(FutureOr<void> Function() close) {
    if (_closed) throw StateError('owners already closed');
    _closers.add(close);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    Object? failure;
    StackTrace? trace;
    for (final close in _closers.reversed) {
      try {
        await close();
      } catch (error, stack) {
        failure ??= error;
        trace ??= stack;
      }
    }
    // Only the lifetime that registered this set may clear its board.
    if (MainTransactionHooks.unregister(this)) bandBoard.clear();
    if (failure != null) Error.throwWithStackTrace(failure, trace!);
  }
}

AppOwners buildOwners() {
  final owners = AppOwners._();
  MainTransactionHooks.register(
    day: core.dayStored,
    activity: core.activityReviewed,
    sync: core.syncCommitted,
    owner: owners,
  );
  return owners;
}

/// Same-isolate wakes borrow the startup lifetime. An independent start owns
/// its lifetime through all awaited work, including post-drain derivation.
Future<T> withStartupOwners<T>(Future<T> Function() body) async {
  final existing = MainTransactionHooks.owner;
  final independent = existing is! AppOwners || existing._closed;
  final owners = independent ? buildOwners() : existing;
  if (independent) owners._temporaryStartup = true;
  owners._startupBorrowers++;
  try {
    return await body();
  } finally {
    owners._startupBorrowers--;
    if (owners._temporaryStartup && owners._startupBorrowers == 0) {
      await owners.close();
    }
  }
}
