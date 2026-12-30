import 'package:sqflite/sqflite.dart';
export 'copy_availability.dart';
import '../data/db.dart';
import '../data/transaction_hooks.dart';
import 'core/small_stores.dart';
import 'core/store_state.dart';
import 'core/transaction_scope.dart';

sealed class StoreWrite<T> {
  const StoreWrite();
}

final class StoreWriteDone<T> extends StoreWrite<T> {
  const StoreWriteDone(this.value);
  final T value;
}

final class StoreWriteRefused<T> extends StoreWrite<T> {
  const StoreWriteRefused(this.state);
  final StoreState state;
}

final class StoreWriteFailed<T> extends StoreWrite<T> {
  const StoreWriteFailed(this.error, this.stack);
  final Object error;
  final StackTrace stack;
}

final class StoreWriteMissingHook<T> extends StoreWrite<T> {
  const StoreWriteMissingHook(this.name);
  final String name;
}

/// One owner over main's existing lifecycle and commit gate. Opens nothing
/// at construction; no independent queue or connection is introduced.
final class StoreGate {
  Future<StoreState> open() async {
    try {
      await LocalDb.instance;
      return const StoreOpen();
    } on StoreRefused catch (e) {
      return e.state;
    }
  }

  /// Internal signed helper: exceptions escape and roll back the transaction.
  Future<T> write<T>(
    Future<T> Function(Transaction) body, {
    required int generation,
  }) {
    if (insideStoreTransaction) {
      throw StateError('StoreGate.write inside transaction');
    }
    return LocalDb.storeWrite(body, generation: generation);
  }

  /// Public AB-18 adapter. Main retains its existing exception contract.
  Future<StoreWrite<T>> run<T>(
    Future<T> Function(Transaction) body, {
    required int generation,
  }) async {
    try {
      return StoreWriteDone(await write(body, generation: generation));
    } on StoreRefused catch (e) {
      return StoreWriteRefused(e.state);
    } on MissingTransactionHook catch (e) {
      return StoreWriteMissingHook(e.name);
    } catch (e, s) {
      return StoreWriteFailed(e, s);
    }
  }

  /// One small write in its own transaction; [body] says if it changed
  /// anything. [prepare] reads what the write needs from outside the store.
  /// The generation is read before it, so a store replaced meanwhile refuses.
  /// The open comes first because a cold open moves the generation too.
  Future<Step> step(
    Future<bool> Function(Transaction) body, {
    Future<void> Function()? prepare,
    int? generation,
  }) async {
    try {
      // A caller with an earlier snapshot must reserve against that snapshot.
      // Otherwise open before capturing, since a cold open advances the epoch.
      if (generation == null) await LocalDb.instance;
      final expected = generation ?? LocalDb.storeGeneration;
      // With a supplied generation and no preparation, even awaiting null
      // would yield before this write reserves the commit gate.
      if (generation == null || prepare != null) await prepare?.call();
      return switch (await run(body, generation: expected)) {
        StoreWriteDone(:final value) =>
          value ? const Done() : const AlreadyDone(),
        StoreWriteRefused(:final state) => StepFailed(StoreRefused(state)),
        StoreWriteMissingHook(:final name) =>
          StepFailed(MissingTransactionHook(name)),
        StoreWriteFailed(:final error) => StepFailed(error),
      };
    } catch (error) {
      return StepFailed(error);
    }
  }

  Future<void> restoreCopy(
    String source, {
    required Future<int> Function() freeBytes,
    Future<void> Function(String)? afterStep,
  }) => LocalDb.restoreStoreCopy(
    source,
    freeBytes: freeBytes,
    afterStep: afterStep,
  );
}
