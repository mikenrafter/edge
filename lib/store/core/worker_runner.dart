import 'dart:async';
import 'dart:isolate';

/// The deadline kills the underlying worker, and all paths release its port.
Future<R> runCancellableIsolate<R>(
  FutureOr<R> Function() compute,
  Duration timeout, {
  String label = 'test',
}) async {
  final port = ReceivePort();
  final (SendPort, FutureOr<Object?> Function()) message = (
    port.sendPort,
    compute,
  );
  final isolate = await Isolate.spawn(
    _cancellableIsolateEntry,
    message,
    onError: port.sendPort,
    onExit: port.sendPort,
  );
  final completer = Completer<R>();
  late final StreamSubscription<dynamic> sub;
  sub = port.listen((msg) {
    if (completer.isCompleted) return;
    if (msg is _IsolateValue) {
      completer.complete(msg.value as R);
    } else if (msg is List) {
      // Our caught-exception report or the `onError` port's uncaught-error
      // format — both 2-element lists of strings.
      completer.completeError(
        StateError(
          msg.isNotEmpty
              ? '$label isolate failed: ${msg.first}'
              : '$label isolate failed with no error detail',
        ),
      );
    } else if (msg == null) {
      // `onExit` — the isolate ended without ever sending a result.
      completer.completeError(
        StateError('$label isolate exited without a result'),
      );
    }
  });
  try {
    return await completer.future.timeout(
      timeout,
      onTimeout: () {
        isolate.kill(priority: Isolate.immediate);
        throw TimeoutException('$label timed out after $timeout');
      },
    );
  } finally {
    await sub.cancel();
    port.close();
    // No-op if it already exited; guarantees a hung isolate never outlives
    // this call.
    isolate.kill(priority: Isolate.immediate);
  }
}

Future<void> _cancellableIsolateEntry(
  (SendPort, FutureOr<Object?> Function()) args,
) async {
  final (sendPort, compute) = args;
  try {
    sendPort.send(_IsolateValue(await compute()));
  } catch (e, st) {
    sendPort.send([e.toString(), st.toString()]);
  }
}

/// Wrapper for a cancellable-isolate result, so a computation whose OWN result
/// happens to be a `List` (the uncaught-error wire format) or `null` (the
/// `onExit` signal) can never be misread as a failure.
class _IsolateValue {
  final Object? value;
  const _IsolateValue(this.value);
}
