import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/vendor_sleep.dart';

void main() {
  test('vendor_offsets_and_gap_markers_match', () {
    const night = VendorNight(
      deviceId: 'ring',
      source: 'pebble',
      decodedAtSec: 220,
      epochs: [VendorEpoch(100, 130, 'light'), VendorEpoch(160, 190, 'deep')],
    );
    expect((night.onsetSec, night.offsetSec), (100, 190));
    final points = [
      {'t': 100, 'stage': 'light'},
      {'t': 130, 'stage': 'unobserved'},
      {'t': 160, 'stage': 'deep'},
    ];
    expect(vendorHypnogram(night.epochs, 210), [
      ...points,
      {'t': 190, 'stage': 'unobserved'},
      {'t': 210, 'stage': 'unobserved'},
    ]);
    expect(vendorHypnogram(night.epochs, 190), [
      ...points,
      {'t': 190, 'stage': 'deep'},
    ]);
    expect(
      vendorHypnogram(const [VendorEpoch(100, 130, 'light'), VendorEpoch(130, 160, 'deep')], 160),
      [
        points.first,
        {'t': 130, 'stage': 'deep'},
        {'t': 160, 'stage': 'deep'},
      ],
    );
  });

  test('unsupported_stages_remain_absent', () {
    expect(vendorStagesReported('miband234'), {'wake', 'light', 'deep'});
    expect(vendorStagesReported('pebble'), {'light', 'deep'});
    expect(vendorStagesReported('hr_5min_window'), isEmpty);
    for (final family in [null, 'unknown']) {
      expect(vendorStagesReported(family), {'wake', 'light', 'deep', 'rem'});
    }
    const epochs = [VendorEpoch(0, 30, 'light'), VendorEpoch(30, 60, 'deep')];
    expect(vendorStageSeconds(epochs), {'light': 30, 'deep': 30});
    expect(vendorStageMinutes(epochs), {'light': 0, 'deep': 0});
  });

  test('stage_and_sleep_totals_preserve_seconds', () {
    for (final split in [false, true]) {
      final epochs = [
        const VendorEpoch(0, 30, 'light'),
        const VendorEpoch(30, 60, 'deep'),
        const VendorEpoch(60, 120, 'wake'),
        if (split) ...const [VendorEpoch(120, 150, 'light'), VendorEpoch(150, 180, 'light')] else
          const VendorEpoch(120, 180, 'light'),
        const VendorEpoch(180, 180, 'rem'),
        const VendorEpoch(180, 170, 'rem'),
      ];
      expect(vendorStageSeconds(epochs), {'light': 90, 'deep': 30, 'wake': 60});
      expect(vendorStageMinutes(epochs), {'light': 1, 'deep': 0, 'wake': 1});
      expect(vendorSleepMinutes(epochs), 2);
    }
  });
}
