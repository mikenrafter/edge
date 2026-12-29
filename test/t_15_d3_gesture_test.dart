import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/gestures/device_action.dart';
import 'package:openstrap_edge/gestures/gesture_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'support/failing_preferences_store.dart';

const _live = 'gesture_double_tap';
const _capture = 'gesture_double_tap.capture';

class _RejectBeforeWrite extends FailingPreferencesStore {
  _RejectBeforeWrite(SharedPreferencesStorePlatform store)
    : super(store, key: _capture);

  @override
  Future<bool> setValue(String type, String key, Object value) async =>
      key == 'flutter.$_capture' ? false : delegate.setValue(type, key, value);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('openstrap/device_actions');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late SharedPreferences prefs;
  late SharedPreferencesStorePlatform disk;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    disk = SharedPreferencesStorePlatform.instance;
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => <String>['ring_phone'],
    );
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    SharedPreferencesStorePlatform.instance = disk;
  });

  group('t_15_d3', () {
    test('an optimistic cache entry cannot authorize the reset', () async {
      await prefs.setString(_live, 'torch');
      SharedPreferencesStorePlatform.instance = _RejectBeforeWrite(disk);
      await GestureSettings().bootstrap();
      await GestureSettings().bootstrap();
      await prefs.reload();
      expect(prefs.get(_live), 'torch');
      expect(prefs.get(_capture), isNull);
      SharedPreferencesStorePlatform.instance = disk;
      await GestureSettings().bootstrap();
      await prefs.reload();
      expect(prefs.get(_capture), jsonEncode('torch'));
      expect(prefs.get(_live), 'none');
    });

    test('a different legacy snapshot cannot authorize the reset', () async {
      await prefs.setString(_live, 'torch');
      await prefs.setString(_capture, jsonEncode('volume_up'));
      await GestureSettings().bootstrap();
      await prefs.reload();
      expect(prefs.get(_capture), jsonEncode('volume_up'));
      expect(prefs.get(_live), 'torch');
    });

    test('bootstrap_then_old_gesture_keys', () async {
      final settings = GestureSettings();
      await settings.bootstrap();
      expect(prefs.getKeys(), isEmpty);
      // A restore can land after foreground startup. A default on the
      // first bootstrap must not consume the one legacy capture.
      await prefs.setString(_live, 'torch');
      await settings.bootstrap();
      expect(settings.doubleTap, DeviceAction.none);
      await prefs.reload();
      expect(prefs.get(_capture), jsonEncode('torch'));
      expect(prefs.get(_live), 'none');
      await settings.setDoubleTap(DeviceAction.ringPhone);
      for (var i = 0; i < 2; i++) {
        await GestureSettings().bootstrap();
        await prefs.reload();
        expect(prefs.get(_live), 'ring_phone');
        expect(prefs.get(_capture), jsonEncode('torch'));
      }
    });

    for (final throws in [true, false]) {
      test('interrupted_capture (throws=$throws)', () async {
        await prefs.setString(_live, 'torch');
        await prefs.setString('theme_choice', 'dark');
        SharedPreferencesStorePlatform.instance = FailingPreferencesStore(
          disk,
          key: _capture,
          throws: throws,
        );
        final settings = GestureSettings();
        await settings.bootstrap();
        expect(settings.doubleTap, DeviceAction.none);
        await prefs.reload();
        expect(prefs.get(_live), 'torch', reason: 'no acknowledged snapshot');
        expect(prefs.get('theme_choice'), 'dark');
        for (var i = 0; i < 2; i++) {
          await GestureSettings().bootstrap();
          await prefs.reload();
          expect(prefs.get(_live), 'none');
          expect(prefs.get(_capture), jsonEncode('torch'));
          expect(prefs.get('theme_choice'), 'dark');
        }
      });
    }

    test('a later choice wins while capabilities are in flight', () async {
      await prefs.setString(_live, 'torch');
      messenger.setMockMethodCallHandler(channel, (_) async {
        await prefs.setString(_live, 'ring_phone');
        return <String>['ring_phone'];
      });
      await GestureSettings().bootstrap();
      expect(prefs.get(_live), 'ring_phone');
    });
  });
}
