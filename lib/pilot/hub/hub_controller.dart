// Owner: HubController owns the hub's working copy of NotificationPrefs and the
// stored patterns. Every write goes through SettingsRepository.update, the same
// seam NotificationSettings uses, so the hub and Settings > Alerts never
// disagree: the hub adds no storage of its own (pilot-9).
import 'package:flutter/foundation.dart';
import '../../haptics/pattern_store.dart' show SavedHapticPattern;
import '../../notify/alert_rule.dart';
import '../../notify/buzz_sequence.dart';
import '../../notify/notification_prefs.dart';
import '../../notify/notification_relay.dart';
import '../../settings/settings_repository.dart';
import 'hub_policy.dart';

/// The relay channels behind the other-app rows (apps, calls, phone clock
/// alarms), seen through the one thing the hub needs.
abstract class HubChannels implements Listenable {
  bool isOn(String channel);
  Future<void> setOn(String channel, bool on);

  /// "8 of 41 apps": the apps that buzz the band, and the apps seen so far.
  (int on, int seen) get apps;
}

class RelayHubChannels extends ChangeNotifier implements HubChannels {
  RelayHubChannels(this.relay) { relay.addListener(notifyListeners); }
  final NotificationRelay relay;
  @override void dispose() { relay.removeListener(notifyListeners); super.dispose(); }
  @override bool isOn(String c) => (relay.controller.channels[c] ?? ChannelConfig.forChannel(c)).enabled && relay.enabled;
  @override Future<void> setOn(String c, bool on) => relay.setChannel(
      c, (relay.controller.channels[c] ?? ChannelConfig.forChannel(c)).copyWith(enabled: on));
  @override (int, int) get apps {
    final seen = relay.seenPackages;
    return (seen.where(relay.isAppEnabled).length, seen.length);
  }
}

class HubController extends ChangeNotifier {
  HubController({this.channels, Future<NotificationPrefs> Function()? read,
    Future<void> Function(NotificationPrefs)? write, this.after,
    Future<List<SavedHapticPattern>> Function()? readPatterns})
    : _read = read ?? NotificationPrefs.load,
      _write = write ?? _defaultWrite,
      _readPatterns = readPatterns ?? _defaultPatterns;

  static Future<void> _defaultWrite(NotificationPrefs next) => SettingsRepository.instance
      .update((d) => d.alerts = next, sections: {SettingsSection.alerts}).then<void>((_) {});
  static Future<List<SavedHapticPattern>> _defaultPatterns() async =>
      (await SettingsRepository.instance.patterns()).list;

  final HubChannels? channels;
  /// Runs after a save, like NotificationSettings._apply: re-arm reminders,
  /// the water timer and the battery threshold.
  final Future<void> Function(NotificationPrefs next)? after;
  final Future<NotificationPrefs> Function() _read;
  final Future<void> Function(NotificationPrefs) _write;
  final Future<List<SavedHapticPattern>> Function() _readPatterns;

  NotificationPrefs prefs = const NotificationPrefs();
  List<SavedHapticPattern> patterns = const [];
  bool loaded = false;
  String? error;

  Future<void> load() async {
    try {
      prefs = await _read();
      try { patterns = await _readPatterns(); } catch (_) { /* Unnamed rows say Default. */ }
      error = null;
    } catch (e) {
      error = e.toString();
    }
    loaded = true;
    notifyListeners();
  }

  /// Optimistic: the row moves at once; a refused write reloads the stored value.
  Future<void> _apply(NotificationPrefs next) async {
    prefs = next;
    notifyListeners();
    try {
      await _write(next);
      await after?.call(next);
    } catch (e) {
      error = e.toString();
      try { prefs = await _read(); } catch (_) {}
      notifyListeners();
    }
  }

  AlertRule rule(String id) => prefs.alertRule(id);

  HubRoute routeOf(HubItem it) {
    if (!it.isRule) {
      final ch = channels;
      return ch != null && ch.isOn(it.channel!) ? HubRoute.band : HubRoute.off;
    }
    return hubRouteOf(rule(it.id));
  }

  /// Band, phone, both or off, written to the existing AlertRule (or relay
  /// channel). [HubRoute.then] has no storage and is refused.
  Future<void> setRoute(HubItem it, HubRoute r) async {
    final mask = hubMask(r);
    if (mask == null) return;
    if (!it.isRule) {
      if (hubHasPhone(r)) return;
      await channels?.setOn(it.channel!, mask != 0);
      notifyListeners();
      return;
    }
    final cur = rule(it.id);
    await _apply(prefs.withAlertRule({...cur.toJson(), 'enabled': mask != 0, 'destinations': mask}));
  }

  Future<void> setPattern(String ruleId, BuzzSequence? s) {
    final cur = rule(ruleId).toJson();
    if (s == null) { cur.remove('buzzSequence'); } else { cur['buzzSequence'] = s.toJson(); }
    return _apply(prefs.withAlertRule(cur));
  }

  Future<void> setWaterEvery(int min) => _apply(prefs.copyWith(waterIntervalMin: min));
  Future<void> setWaterAssume(bool on) => _apply(on
      ? prefs.copyWith(waterAssumeDrank: true, waterAssumeSinceMs: DateTime.now().millisecondsSinceEpoch)
      : prefs.copyWith(waterAssumeDrank: false));
  Future<void> setBatteryPct(int pct) => _apply(prefs.copyWith(batteryAlertPct: pct));
}
