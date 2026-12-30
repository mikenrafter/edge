import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_timezone/flutter_timezone.dart';

import '../store/core/small_stores.dart';

/// Tells [ZoneLog] where the phone's clock is set: whenever [capture] is
/// called, and on Android at the moment it changes. Works only while the app
/// runs. A change made while it was stopped is caught at the next open, with
/// that later time.
final class ZoneWatch {
  ZoneWatch(this._log);
  final ZoneLog _log;

  /// Native side: ZoneChanges.kt.
  static const _changes = EventChannel('openstrap/zone_changes');
  static const _patience = Duration(seconds: 6);

  StreamSubscription<Object?>? _listening;
  bool _closed = false;

  void start() {
    if (_closed || defaultTargetPlatform != TargetPlatform.android) return;
    _listening ??= _changes.receiveBroadcastStream().listen(
      (event) async {
        // The phone reads all three together as the change happens.
        if (event case {
          'zone': final String zone,
          'offsetMin': final int offset,
          'atMs': final int at,
        }) {
          _report(await _log.saw(zone, offset, at));
        } else {
          _report(const StepFailed(FormatException('zone event')));
        }
      },
      onError: (Object error) => _report(StepFailed(error)),
    );
  }

  Future<void> capture() async => _report(await _log.observe(_read));

  Future<ZoneSample> _read() async {
    final zone = await FlutterTimezone.getLocalTimezone().timeout(_patience);
    final now = DateTime.now();
    // The id and the offset come from two calls. The same id on both sides of
    // the offset shows that they belong together.
    final again = await FlutterTimezone.getLocalTimezone().timeout(_patience);
    if (_closed || again != zone) {
      throw StateError('The zone changed or the watch closed during the read');
    }
    return (
      zoneId: zone,
      offsetMin: now.timeZoneOffset.inMinutes,
      atMs: now.millisecondsSinceEpoch,
    );
  }

  // The next resume tries again. The line leaves out where the phone is.
  void _report(Step step) {
    if (step case StepFailed(:final error)) {
      debugPrint('[zone] not recorded: ${error.runtimeType}');
    }
  }

  Future<void> close() async {
    _closed = true;
    await _listening?.cancel();
    _listening = null;
  }
}
