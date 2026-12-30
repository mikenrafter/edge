import 'dart:io';

/// CLI diagnostics stay off the JSON channel. Library callers can omit this.
class BorderProgress {
  final _total = Stopwatch()..start();
  final _phase = Stopwatch();
  final _times = <String>[];
  String _name = '';
  int _units = 0;
  int _last = 0;

  String _seconds(Stopwatch watch) =>
      (watch.elapsedMicroseconds / 1e6).toStringAsFixed(3);

  void start(String name) {
    _name = name;
    _units = _last = 0;
    _phase
      ..reset()
      ..start();
    report('start');
  }

  void report(String message) {
    stderr.writeln('[borders] $_name $message elapsed=${_seconds(_phase)}s');
    _last = _phase.elapsed.inSeconds;
  }

  void unit(String path) {
    _units++;
    if (_units % 100 == 0 || _phase.elapsed.inSeconds - _last >= 5) {
      report('units=$_units $path');
    }
  }

  void complete(String counts) {
    _phase.stop();
    _times.add('$_name=${_seconds(_phase)}s');
    report('complete $counts');
  }

  List<String> get timings => List.unmodifiable(_times);

  void include(List<String> parallel) => _times.addAll(parallel);

  Duration get elapsed => _total.elapsed;

  void finish() {
    _total.stop();
    stderr.writeln(
      '[borders] total=${(_total.elapsedMicroseconds / 1e6).toStringAsFixed(6)}s ${_times.join(' ')}',
    );
  }
}
