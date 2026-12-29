import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/accepted_naps.dart' as previous_composer;
import 'package:openstrap_edge/compute/manual_session.dart' as previous_workout;
import 'package:openstrap_edge/compute/nap_edits.dart' as previous_edits;
import 'package:openstrap_edge/days/core/accepted_naps.dart';
import 'package:openstrap_edge/days/core/manual_window.dart';
import 'package:openstrap_edge/days/core/nap_edits.dart';

void main() {
  test('half_open_windows_reject_only_real_overlap', () {
    expect(previous_workout.SessionSpan, same(SessionSpan));
    expect(previous_workout.ManualWindowError, same(ManualWindowError));
    expect(previous_workout.ManualWindowException, same(ManualWindowException));
    expect(previous_workout.validateManualWindow, same(validateManualWindow));

    ManualWindowError? check(int start, int end, {String? editingId}) =>
        validateManualWindow(
          startSec: start,
          endSec: end,
          nowSec: 900,
          editingId: editingId,
          existing: const [
            SessionSpan('saved', 200, 300),
            // The caller supplies now as the missing end of a live session.
            SessionSpan('stranded', 700, 900),
          ],
        );
    expect(check(100, 200), isNull);
    expect(check(300, 700), isNull);
    expect(check(100, 201), ManualWindowError.overlapsExisting);
    expect(check(299, 400), ManualWindowError.overlapsExisting);
    expect(check(200, 300, editingId: 'saved'), isNull);
    expect(
      check(600, 701, editingId: 'saved'),
      ManualWindowError.overlapsExisting,
    );
    const naps = [
      {'start': 200, 'end': 500},
    ];
    expect(napOverlapsExisting(500, 800, naps), isFalse);
    expect(napOverlapsExisting(499, 800, naps), isTrue);
  });

  test('manual_limits_are_inclusive', () {
    expect(previous_edits.manualNapWindowIsValid, same(manualNapWindowIsValid));
    expect(
      previous_edits.manualNapWindowHasEnded,
      same(manualNapWindowHasEnded),
    );
    ManualWindowError? workout(int seconds) => validateManualWindow(
      startSec: 100,
      endSec: 100 + seconds,
      nowSec: 86500,
    );
    expect(workout(-1), ManualWindowError.endNotAfterStart);
    expect(workout(0), ManualWindowError.endNotAfterStart);
    expect(workout(59), ManualWindowError.tooShort);
    for (final d in [60, 61, 86399, 86400]) {
      expect(workout(d), isNull, reason: '$d seconds');
    }
    expect(workout(86401), ManualWindowError.tooLong);
    expect(
      validateManualWindow(startSec: 100, endSec: 160, nowSec: 159),
      ManualWindowError.inFuture,
    );
    for (final d in [-1, 0, 299, 10801]) {
      expect(
        manualNapWindowIsValid(100, 100 + d),
        isFalse,
        reason: '$d seconds',
      );
    }
    for (final d in [300, 301, 10799, 10800]) {
      expect(
        manualNapWindowIsValid(100, 100 + d),
        isTrue,
        reason: '$d seconds',
      );
    }
    expect(manualNapWindowHasEnded(400, 399), isFalse);
    expect(manualNapWindowHasEnded(400, 400), isTrue);
  });

  test('accepted_naps_preserve_absence_and_user_decisions', () {
    expect(previous_edits.NapEdit, same(NapEdit));
    expect(previous_edits.NapEditKind, same(NapEditKind));
    expect(previous_edits.applyNapEdits, same(applyNapEdits));
    expect(previous_composer.composeAcceptedNaps, same(composeAcceptedNaps));
    const rejection = NapEdit(
      kind: NapEditKind.rejected,
      startSec: 0,
      endSec: 300,
    );
    expect(
      applyNapEdits(
        [
          {'start': 0, 'end': 300},
        ],
        [rejection],
      ),
      isEmpty,
    );
    final bundle = <String, dynamic>{
      'sleep': {
        'window': {
          'value': {'onset_ms': 1000000, 'offset_ms': 3000000},
        },
      },
    };
    NapEdit snapshot(int start, {bool auto = false}) => NapEdit(
      kind: NapEditKind.added,
      startSec: start,
      endSec: start + 600,
      snapshot: {
        'source': auto ? 'detector' : 'legacy',
        'duration_min': 10,
        'auto_logged': auto,
      },
    );
    composeAcceptedNaps(
      bundle,
      [
        rejection,
        snapshot(999),
        snapshot(1600),
        const NapEdit(kind: NapEditKind.added, startSec: 2200, endSec: 2500),
        snapshot(2700, auto: true),
        snapshot(4000, auto: true),
      ],
      nearbyWindows: [(onsetMs: 4301000, offsetMs: 4700000)],
    );
    final naps = bundle['naps']['value'] as List;
    expect(naps.map((n) => n['start']), [999, 2200, 4000]);
    expect(naps[1]['source'], 'manual');
    expect(naps[1]['confidence'], isNull);
    expect(bundle['scalars']['nap_min'], 25);
    expect(bundle['sleep_periods']['total_asleep_min'], isNull);
    final replay = jsonDecode(jsonEncode(bundle)) as Map<String, dynamic>;
    composeAcceptedNaps(replay, [rejection]);
    expect(replay['naps']['assessment_complete'], isFalse);
    expect(replay['naps']['value'], isNull);
    expect(replay['naps']['count'], isNull);
    expect(replay['scalars']['nap_min'], isNull);
    expect(replay['sleep_periods']['total_asleep_min'], isNull);
  });
}
