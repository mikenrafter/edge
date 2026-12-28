import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'package:flutter_test/flutter_test.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:openstrap_edge/store/core/worker_runner.dart';
import 'package:openstrap_edge/store/core/sampling.dart';
import 'package:openstrap_edge/compute/substrate.dart' as old;
import 'package:openstrap_edge/compute/inputs/garmin_inputs.dart' as garmin;
import 'package:openstrap_edge/compute/manual_session.dart' as session;

void main() {
  test('U03 moved sampling functions retain the original AST bodies', () {
    final moved = parseString(content:File('lib/store/core/sampling.dart').readAsStringSync()).unit.declarations.whereType<FunctionDeclaration>().toList();
    for(final source in ['lib/compute/substrate.dart','lib/compute/manual_session.dart']) {
      final old=Process.runSync('git',['show','69d521a5f:$source']);
      expect(old.exitCode,0);
      final functions=parseString(content:old.stdout as String).unit.declarations.whereType<FunctionDeclaration>();
      for(final function in functions.where((f)=>moved.any((m)=>m.name.lexeme==f.name.lexeme))) {
        expect(moved.singleWhere((m)=>m.name.lexeme==function.name.lexeme).functionExpression.body.toSource(),function.functionExpression.body.toSource(),reason:function.name.lexeme);
      }
    }
  });
  test(
    'U03 worker leaf accepts sendable captures and returns null and lists',
    () async {
      const input = [20, 22];
      expect(
        await runCancellableIsolate(
          () => input.reduce((a, b) => a + b),
          const Duration(seconds: 2),
        ),
        42,
      );
      expect(
        await runCancellableIsolate(
          () => ['value', 'not an error'],
          const Duration(seconds: 2),
        ),
        ['value', 'not an error'],
      );
      expect(
        await runCancellableIsolate<Object?>(
          () => null,
          const Duration(seconds: 2),
        ),
        isNull,
      );
    },
  );
  test(
    'U03 worker exception and timeout clean up the underlying isolate',
    () async {
      await expectLater(
        runCancellableIsolate<int>(
          () => throw StateError('fail'),
          const Duration(seconds: 2),
        ),
        throwsStateError,
      );
      final receive = ReceivePort();
      var messages = 0;
      final sub = receive.listen((_) {
        messages++;
      });
      final send = receive.sendPort;
      await expectLater(
        runCancellableIsolate<int>(() async {
          final timer = Timer.periodic(const Duration(milliseconds: 5), (_) {
            send.send(1);
          });
          await Completer<void>().future;
          timer.cancel();
          return 0;
        }, const Duration(milliseconds: 200)),
        throwsA(isA<TimeoutException>()),
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));
      final stopped = messages;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(stopped, greaterThan(0));
      expect(messages, stopped);
      await sub.cancel();
      receive.close();
      expect(
        await runCancellableIsolate(() => 7, const Duration(seconds: 2)),
        7,
      );
    },
  );
  test(
    'U03 beat placement and physiological refusal match the old exports',
    () {
      expect(beatTimesMs(100, 16384, [800, 900]), [99600, 100500]);
      expect(beatTimesMs(100, 16384, [800, 0, 900]), [null, 99600, 100500]);
      for (final tick in [null, -1, 0, 16384, 32767, 32768]) {
        expect(
          beatTimesMs(100, tick, [250, 800, 2400]),
          old.beatTimesMs(100, tick, [250, 800, 2400]),
        );
      }
      expect(plausibleHrOrNull(24), isNull);
      expect(plausibleHrOrNull(230), 230);
      expect(plausibleRrOrNull(249), isNull);
      expect(plausibleRrOrNull(2400), 2400);
      expect(accelPlausible(0, 0, 0), isFalse);
      final axis = [2.0, 1.0, 3.0];
      monotonizeBeatAxis(axis);
      expect(axis, [2.0, 2.0, 3.0]);
    },
  );
  test(
    'U03 sparse cadence and end-bounded spans retain their exact values',
    () {
      expect(kHrCadenceSec, {
        'garmin': 60,
        'helio_strap': 60,
        'polar_loop': 300,
        'pebble': 60,
        'miband234': 60,
        'ultrahuman': 300,
        'colmi': 300,
        'oura': 300,
      });
      expect(kHrCadenceSec, garmin.kHrCadenceSec);
      expect(sampleSpansSec([0, 60, 300], capsSec: [60, 60, 60], endSec: 330), [
        60,
        60,
        30,
      ]);
      expect(
        sampleSpansSec([0, 60, 300], capSec: 60),
        session.sampleSpansSec([0, 60, 300], capSec: 60),
      );
      expect(medianGapSec([0, 60, 300]), 240);
    },
  );
  test(
    'U03 lower consumers import leaves and leaves never reach raw decoding',
    () {
      for (final path in [
        'lib/data/db.dart',
        'lib/data/local_repository_impl.dart',
      ]) {
        final imports = parseString(
          content: File(path).readAsStringSync(),
        ).unit.directives.whereType<ImportDirective>();
        expect(
          imports.any(
            (d) => d.uri.stringValue == '../store/core/sampling.dart',
          ),
          isTrue,
        );
        expect(
          imports.any((d) => d.uri.stringValue == '../compute/substrate.dart'),
          isFalse,
        );
        expect(
          imports.any(
            (d) => d.uri.stringValue == '../compute/inputs/garmin_inputs.dart',
          ),
          isFalse,
        );
      }
      for (final name in ['sampling', 'worker_runner']) {
        final imports = parseString(
          content: File('lib/store/core/$name.dart').readAsStringSync(),
        ).unit.directives.whereType<ImportDirective>();
        expect(
          imports.every((d) => d.uri.stringValue!.startsWith('dart:')),
          isTrue,
        );
      }
    },
  );
}
