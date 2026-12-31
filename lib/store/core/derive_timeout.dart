import 'dart:async';

/// The caller stopped waiting, but the same durable job can still finish.
class DeriveSaveTimeout extends TimeoutException {
  DeriveSaveTimeout(Duration duration, this.saved)
      : super('Calculation still pending', duration);

  final Future<bool> saved;
}
