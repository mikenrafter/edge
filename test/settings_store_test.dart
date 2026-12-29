import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/gestures/device_action.dart';
import 'package:openstrap_edge/store/store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('bad_value_stays_stored_and_reads_unknown', () async {
    SharedPreferences.setMockInitialValues({
      'gesture_double_tap': 42,
      'gesture_double_tap.capture': '{broken',
    });
    final settings = await SettingsStore.open();
    final prefs = await SharedPreferences.getInstance();
    expect(settings.read(doubleTapSetting), isNull);
    expect(settings.read(legacyDoubleTap), isNull);
    await prefs.reload();
    expect(prefs.get('gesture_double_tap'), 42);
    expect(prefs.get('gesture_double_tap.capture'), '{broken');
    await prefs.setString('gesture_double_tap', 'future_action');
    expect(DeviceActionX.fromId(settings.read(doubleTapSetting)), isNull);
    await prefs.reload();
    expect(prefs.get('gesture_double_tap'), 'future_action');
    expect(
      await settings.write(doubleTapSetting, DeviceAction.torch.id),
      isTrue,
    );
    expect(await settings.captureBeforeReset('torch'), isFalse);
    await prefs.reload();
    expect(settings.read(doubleTapSetting), 'torch');
    expect(prefs.get('gesture_double_tap.capture'), '{broken');
  });

  test('typed access requires a registered fixed description', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await SettingsStore.open();
    for (final name in [
      'gesture_double_tap',
      'unlisted',
      'nudge.any.dismissed',
    ]) {
      final other = StoredSetting<String>(
        name,
        StoredKind.choice,
        (value) => value,
        (value) => value,
      );
      expect(() => store.read(other), throwsArgumentError);
      await expectLater(store.write(other, 'torch'), throwsArgumentError);
    }
    expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
  });
}
