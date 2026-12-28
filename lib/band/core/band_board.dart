// Startup owns the board. Connection and feature owners publish only their
// selected handoffs; absent fields retain the existing unavailable behavior.
// Commands, permits and buzz results acquire their full contracts in B1/H1.
abstract interface class BandLine {}

abstract interface class AlarmTimes {}

abstract interface class WakeOutputs {}

abstract interface class BuzzResult {}

typedef ShortcutBuzz = Future<BuzzResult> Function();

final class BandBoard {
  BandBoard._();
  static const fieldNames = {
    'line',
    'alarmTimes',
    'outputs',
    'mainAlarmOn',
    'shortcutBuzz',
  };
  BandLine? line;
  AlarmTimes? alarmTimes;
  WakeOutputs? outputs;
  bool? mainAlarmOn;
  ShortcutBuzz? shortcutBuzz;

  void clear() {
    line = null;
    alarmTimes = null;
    outputs = null;
    mainAlarmOn = null;
    shortcutBuzz = null;
  }
}

final BandBoard bandBoard = BandBoard._();
