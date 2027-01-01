// The words Home's card and the device pages show for a band out of reach.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/band/core/band_status.dart';
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/ui2/profile/devices.dart' show bandStatusText;

void main() {
  testWidgets('a band status reads in the language on screen', (t) async {
    late BandStatus shown;
    await t.pumpWidget(Localizations(
      locale: const Locale('de'),
      delegates: AppLocalizations.localizationsDelegates,
      child: Builder(builder: (c) {
        shown = bandStatusText(
            c, const BandStatus(BandCondition.bluetoothOff, 'title', 'why'));
        return const SizedBox.shrink();
      }),
    ));
    await t.pumpAndSettle();
    expect(shown.condition, BandCondition.bluetoothOff);
    expect(shown.title, 'Bluetooth ist ausgeschaltet');
    expect(shown.reason, isNot('why'));
  });
}
