// Owner: PilotFlags owns the three independent Labs opt-ins.
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../state/prefs.dart';

enum PilotFlag {
  sleepSummary('pilot.day_timeline.sleep'),
  observations('pilot.observations'),
  alarmScreen('pilot.alarm_screen'),
  wakeMethods('pilot.wake_methods'),
  /// Alarms hub pilot: a 2 px line of every event on each alarm card. Off by default; the owner wants it optional.
  alarmHairline('pilot.alarm_hairline'),
  /// Pilot-9: the tabbed alarms hub (Alarms, Timers, Reminders, Notifications).
  /// Needs the alarm pilot, whose list it embeds.
  alarmsHub('pilot.alarms_hub'),
  timelines('pilot.timelines'),
  syncStrip('pilot.sync_strip'),
  homeHeader('labs.home_header',
      byDefault: String.fromEnvironment('OPENSTRAP_SOURCE_TAG') == 'pilot-6'),
  /// Owner m249: SubTabs share the row's width equally. Default ON; off is
  /// the original scrolling pills.
  fullWidthTabs('ui.full_width_tabs', byDefault: true);
  const PilotFlag(this.key, {this.byDefault = false});
  final String key;
  final bool byDefault;
  bool get enabled => Prefs.getBool(key, byDefault);
}

class PilotFlags {
  static final revision = ValueNotifier(0);
  static Future<void> set(PilotFlag flag, bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setBool(flag.key, enabled)) {
      throw StateError('Pilot preference was not saved');
    }
    await Prefs.reload();
    revision.value++;
  }
}
