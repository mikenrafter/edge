import 'package:openstrap_edge/journal/core/journal_days.dart';
import 'package:openstrap_edge/store/core/small_stores.dart';

/// A fresh value is supplied at edit time so tests can change it after load.
final class TestDays implements JournalDays {
  TestDays(this.read, this.write);
  final JournalDay Function(String) read;
  final Future<void> Function(String, List<String>, String) write;
  final attempts = <String>[];
  Future<Step?> Function(String)? before;
  int generation = 0;
  Object? captureError;

  @override
  Future<JournalBinding> openEditor() async => (edit: capture(), check: () async {});

  @override
  JournalEdit capture() {
    final captured = generation;
    final error = captureError;
    return (date, change, {bool replace = false}) async {
      attempts.add(date);
      if (error != null) return StepFailed(error);
      final refusal = await before?.call(date);
      if (refusal != null) return refusal;
      if (captured != generation) return StepFailed(StateError('stale'));
      final next = change(replace ? JournalDay(date, [], '') : read(date));
      await write(date, next.tags, next.note);
      return const Done();
    };
  }

  @override
  Future<Step> edit(String date, JournalChange change) => capture()(date, change);
}
