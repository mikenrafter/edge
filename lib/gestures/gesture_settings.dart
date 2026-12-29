// gesture_settings.dart — the persisted band-gesture → action mapping, plus the
// per-platform set of supported actions. SettingsStore owns the preference
// writes and the one-time recovery copy before a platform reset.

import 'package:flutter/foundation.dart';
import '../store/store.dart' show SettingsStore, doubleTapSetting;

import '../platform/device_actions.dart';
import 'device_action.dart';

class GestureSettings extends ChangeNotifier {
  /// What a double-tap currently does. Defaults to nothing — opt-in, so we never
  /// surprise a user (or pay the iOS bg keep-alive cost) until they pick an action.
  DeviceAction doubleTap = DeviceAction.none;

  /// Actions offerable on THIS platform: `none` always, plus whatever native says
  /// it can do. Until bootstrap() runs we only know `none`.
  Set<DeviceAction> supported = {DeviceAction.none};

  /// Load the saved mapping and query native capabilities. Call once at startup.
  Future<void> bootstrap() async {
    final settings = await SettingsStore.open();
    final saved = settings.read(doubleTapSetting);
    doubleTap = DeviceActionX.fromId(saved) ?? DeviceAction.none;

    final caps = await DeviceActions.capabilities();
    supported = {
      DeviceAction.none,
      // In-app actions act on our own app, so they're offerable everywhere.
      ...DeviceAction.values.where((a) => a.isInApp),
      // Native actions: only what this platform reported it can do.
      ...?caps?.map(DeviceActionX.fromId).whereType<DeviceAction>(),
    };

    // If a previously-chosen action isn't supported here (e.g. settings synced from
    // an Android backup onto an iPhone), fall back to none rather than silently
    // mapping to something unsupported.
    // Skipped when the query itself failed (caps == null): that says nothing about
    // support, so keep the saved choice rather than erasing it.
    if (caps == null) {
      supported.add(doubleTap); // keep the active mapping visible in the picker
    } else if (!supported.contains(doubleTap)) {
      doubleTap = DeviceAction.none;
      // Keep the live fallback, but never destroy an uncaptured setting.
      if (saved != null && await settings.captureBeforeReset(saved)) {
        await settings.write(doubleTapSetting, doubleTap.id);
      }
    }
    notifyListeners();
  }

  Future<void> setDoubleTap(DeviceAction action) async {
    if (action == doubleTap) return;
    doubleTap = action;
    final settings = await SettingsStore.open();
    await settings.write(doubleTapSetting, action.id);
    notifyListeners();
  }

  /// True once the user has mapped a real-time action — callers can use this to
  /// decide whether the iOS background BLE keep-alive is worth enabling.
  bool get hasActiveMapping => doubleTap != DeviceAction.none;
}
