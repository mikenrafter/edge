// Owner: this file is the pure rules of the alarms hub (pilot-9): which items the
// Reminders and Notifications tabs list, how an AlertRule maps to the one
// band/phone button, and why a choice is disabled. No widgets, no storage, so
// the rules are testable on their own.
import 'package:flutter/widgets.dart' show Color, IconData;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../notify/alert_policy.dart';
import '../../notify/alert_rule.dart';

// Mock-up v8 palette (--med, --grad, --water, --move, --sleep, --hr, --phone, grey).
const kHubMed = Color(0xFF5ED3C3), kHubGrad = Color(0xFFF2C94C), kHubGrey = Color(0xFF9AA6B8),
    kHubWater = Color(0xFF60A5FA), kHubMove = Color(0xFFA3E635), kHubSleep = Color(0xFF8B8CF5),
    kHubHr = Color(0xFFE77070), kHubPhone = Color(0xFFF78FB3), kHubWake = Color(0xFFF5A36B);

/// Where an alert goes. [then] ("Band, then phone") is new behaviour the
/// pilot only shows, disabled.
enum HubRoute { band, phone, both, then, off }

bool hubHasBand(HubRoute r) => r == HubRoute.band || r == HubRoute.both || r == HubRoute.then;
bool hubHasPhone(HubRoute r) => r == HubRoute.phone || r == HubRoute.both || r == HubRoute.then;

/// The stored destination mask for a route; null for [HubRoute.then], which
/// has no storage today.
int? hubMask(HubRoute r) => switch (r) {
  HubRoute.off => 0,
  HubRoute.phone => AlertRule.phone,
  HubRoute.band => AlertRule.band,
  HubRoute.both => AlertRule.phone | AlertRule.band,
  HubRoute.then => null,
};

HubRoute hubRouteOf(AlertRule rule) {
  if (!rule.enabled) return HubRoute.off;
  return switch (rule.destinations) {
    1 => HubRoute.phone,
    2 => HubRoute.band,
    3 => HubRoute.both,
    _ => HubRoute.off,
  };
}

enum HubGroup { atSetTimes, repeating, whenHappens, fromData, device, otherApps }

/// One row. [id] is the AlertRule id; the other-app rows have no AlertRule
/// and instead map to a relay channel ([channel]), the storage the Band
/// notifications screen already uses.
class HubItem {
  const HubItem(this.id, this.name, this.icon, this.color, this.group, {this.channel, this.ext});
  final String id, name;
  final IconData icon;
  final Color color;
  final HubGroup group;
  final String? channel;

  /// Set for kinds another app already notifies for ("Phone app already
  /// rings"): the phone choices are disabled with this as the reason.
  final String? ext;
  bool get isRule => channel == null;
}

const hubReminderItems = [
  HubItem('meds', 'Meds', LucideIcons.pill, kHubMed, HubGroup.atSetTimes),
  HubItem('checkIn', 'Daily check-in', LucideIcons.smile, kHubGrad, HubGroup.atSetTimes),
  HubItem('reminders', 'Weekly lookback', LucideIcons.calendar, kHubGrey, HubGroup.atSetTimes),
  HubItem('water', 'Water', LucideIcons.glassWater, kHubWater, HubGroup.repeating),
  HubItem('movement', 'Movement', LucideIcons.footprints, kHubMove, HubGroup.whenHappens),
  HubItem('windDown', 'Wind-down', LucideIcons.moonStar, kHubSleep, HubGroup.whenHappens),
];

const hubNotificationItems = [
  HubItem('health', 'Health exceptions', LucideIcons.activity, kHubHr, HubGroup.fromData),
  HubItem('recovery', 'Recovery ready', LucideIcons.batteryCharging, kHubMove, HubGroup.fromData),
  HubItem('autoDetect', 'Detected workouts', LucideIcons.dumbbell, kHubHr, HubGroup.fromData),
  HubItem('napDetect', 'Detected naps', LucideIcons.bed, kHubSleep, HubGroup.fromData),
  HubItem('stepGoal', 'Step goal', LucideIcons.footprints, kHubMove, HubGroup.fromData),
  HubItem('device', 'Band battery', LucideIcons.batteryLow, kHubGrad, HubGroup.device),
  HubItem('relay', 'App notifications', LucideIcons.smartphone, kHubPhone, HubGroup.otherApps, channel: 'apps', ext: 'The app already notifies'),
  HubItem('calls', 'Incoming calls', LucideIcons.phoneIncoming, kHubPhone, HubGroup.otherApps, channel: 'calls', ext: 'Phone app already rings'),
  HubItem('clock', 'Phone clock alarms', LucideIcons.alarmClock, kHubPhone, HubGroup.otherApps, channel: 'alarms', ext: 'Clock app already rings'),
];

HubItem? hubItemById(String id) {
  for (final i in [...hubReminderItems, ...hubNotificationItems]) {
    if (i.id == id) return i;
  }
  return null;
}

const hubComingLater = 'Coming in a later pilot';

/// Why [route] cannot be picked for [item], or null. [rule] is the item's
/// stored AlertRule (null for relay-channel rows); [batteryPct] is the
/// battery alert level when the item is the band battery.
String? hubBlockReason(HubItem item, HubRoute route, {AlertRule? rule, int? batteryPct}) {
  if (route == HubRoute.then) return hubComingLater;
  if (route == HubRoute.off) return null;
  if (item.id == 'device' && batteryPct != null && batteryPct <= 0 && hubHasBand(route)) {
    return "Can't buzz at 0%: raise the level";
  }
  if (item.ext != null && hubHasPhone(route)) return "${item.ext}, so we don't";
  if (rule != null && hubHasBand(route) &&
      AlertCapabilityRegistry.destinationSupportReason(rule, 'band') == 'bandScheduleUnavailable') {
    return "The band can't run this schedule yet";
  }
  return null;
}

enum HubQuiet { skip, wait, ring }

/// What quiet time does to this alert today (read-only in the pilot): the
/// same release class AlertPolicy.decide uses.
HubQuiet hubQuietOf(AlertRule rule) => switch (AlertPolicy.releaseClass(rule)) {
  AlertReleaseClass.recurringSlot => HubQuiet.skip,
  AlertReleaseClass.durableDebt => HubQuiet.wait,
  AlertReleaseClass.alwaysPass => HubQuiet.ring,
};

String hubQuietText(HubQuiet q) => switch (q) {
  HubQuiet.skip => 'Skips quiet time',
  HubQuiet.wait => 'Waits out quiet time',
  HubQuiet.ring => 'Rings in quiet time',
};

/// Relay channels follow the global quiet hours except alarms, which pass them.
String hubChannelQuietText(String channel) =>
    channel == 'alarms' ? 'Rings in quiet time' : 'Follows your quiet hours';

String hubRouteText(HubRoute r) => switch (r) {
  HubRoute.off => 'off',
  HubRoute.band => 'band',
  HubRoute.phone => 'phone',
  HubRoute.both => 'band + phone',
  HubRoute.then => 'band, then phone',
};

const hubRoutes = [
  (HubRoute.band, 'Band only', 'a buzz, nothing on the phone'),
  (HubRoute.phone, 'Phone only', 'a notification on the phone'),
  (HubRoute.both, 'Band and phone', 'at once'),
  (HubRoute.then, 'Band, then phone', 'phone after 5 min if unanswered'),
  (HubRoute.off, 'Off', ''),
];

/// The band battery alert levels the stored setting allows (5..40 %).
const hubBatteryLevels = [5, 10, 15, 20, 25, 30, 35, 40];

/// Water intervals on offer: the Settings list, unchanged.
const hubWaterEvery = [(30, '30 min'), (60, '1 h'), (90, '90 min'), (120, '2 h'), (180, '3 h'), (240, '4 h')];

String _everyText(int min) => hubWaterEvery.firstWhere((e) => e.$1 == min, orElse: () => (min, '$min min')).$2;

/// The grey line under a row's name. [apps] is (buzzing, seen) for the relay row.
String hubSubtitle(HubItem it, {required int waterMin, required int batteryPct, (int, int) apps = (0, 0)}) => switch (it.id) {
  'meds' => 'at each scheduled dose',
  'checkIn' => 'an evening prompt',
  'reminders' => 'Sunday evening, when a week found something',
  'water' => 'every ${_everyText(waterMin)}',
  'movement' => 'after 2 h without moving',
  'windDown' => 'about 45 min before bed',
  'health' => 'when something moves from your usual',
  'recovery' => 'when your morning score is ready',
  'autoDetect' => 'workouts the band detected',
  'napDetect' => 'naps the band detected',
  'stepGoal' => 'once, when you reach your goal',
  'device' => 'at $batteryPct% · charging · stops reporting',
  'relay' => apps.$2 == 0 ? 'apps you choose buzz the band' : '${apps.$1} of ${apps.$2} apps buzz the band',
  'calls' => 'buzz for incoming calls',
  'clock' => 'buzz the band too',
  _ => '',
};
