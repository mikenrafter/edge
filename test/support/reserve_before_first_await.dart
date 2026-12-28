import 'dart:async';
import 'package:flutter_test/flutter_test.dart';

/// Shared with the alarm owner: a caller's deadline never frees the writer.
Future<void> reserveBeforeFirstAwait(
  Future<T> Function<T>(Future<T> Function() body) reserve,
) async {
  final release = Completer<void>();
  final entered = Completer<void>();
  var active = 0, maximum = 0;
  final first = reserve<void>(() async {
    active++;
    maximum = active > maximum ? active : maximum;
    entered.complete();
    await release.future;
    active--;
    throw StateError('underlying write failed');
  });
  final failure = expectLater(first, throwsStateError);
  var nextRan = false;
  final next = reserve<void>(() async {
    active++;
    maximum = active > maximum ? active : maximum;
    nextRan = true;
    active--;
  });
  await entered.future;
  await expectLater(
    first.timeout(const Duration(milliseconds: 5)),
    throwsA(isA<TimeoutException>()),
  );
  expect(nextRan, isFalse);
  expect(active, 1);
  release.complete();
  await failure;
  await next;
  expect(nextRan, isTrue);
  expect(maximum, 1);
}
