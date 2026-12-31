import '../days/core/step_calibration_fit.dart';

export '../days/core/step_calibration_fit.dart';

/// A cadence window a calibrated GAIT category owns.
class StepCategoryBand {
  const StepCategoryBand({
    required this.category,
    required this.minSpm,
    required this.maxSpm,
  });

  final StepCategory category;
  final double minSpm;
  final double maxSpm;

  bool contains(double spm) => spm >= minSpm && spm <= maxSpm;
}

/// Band for one gait category from its admitted runs: median cadence, opened by
/// [kCategoryBandSpread] and floored at [kCategoryBandMinWidthSpm].
///
/// The median, not the mean: one run walked at a wrong tempo must not drag the
/// window off the wearer's real cadence. Null for `everyday` (which has no gait
/// band by definition) and for an uncalibrated category.
StepCategoryBand? categoryBand(
  StepCategory category,
  List<StepCalibrationRun> runs,
) {
  if (!category.isGait) return null;
  final cadences = [
    for (final r in runs)
      if (r.category == category &&
          stepRunRejection(r) == null &&
          // A run whose own cadence sits outside the gait band did not walk what
          // this band is meant to describe. Letting it define the band would
          // widen or shift the window onto cadences no gait minute occupies.
          r.cadenceSpm >= kGaitCadenceMinSpm &&
          r.cadenceSpm <= kGaitCadenceMaxSpm)
        r.cadenceSpm,
  ]..sort();
  if (cadences.isEmpty) return null;

  final n = cadences.length;
  final median =
      n.isOdd ? cadences[n ~/ 2] : (cadences[n ~/ 2 - 1] + cadences[n ~/ 2]) / 2;
  final half = (median * kCategoryBandSpread)
      .clamp(kCategoryBandMinWidthSpm / 2, kGaitCadenceMaxSpm)
      .toDouble();
  var lo = median - half;
  var hi = median + half;
  // Clamp to human gait without letting the clamp collapse the band.
  if (lo < kGaitCadenceMinSpm) {
    hi += kGaitCadenceMinSpm - lo;
    lo = kGaitCadenceMinSpm;
  }
  if (hi > kGaitCadenceMaxSpm) {
    lo -= hi - kGaitCadenceMaxSpm;
    hi = kGaitCadenceMaxSpm;
  }
  return StepCategoryBand(
    category: category,
    minSpm: lo < kGaitCadenceMinSpm ? kGaitCadenceMinSpm : lo,
    maxSpm: hi > kGaitCadenceMaxSpm ? kGaitCadenceMaxSpm : hi,
  );
}

/// Which calibrated GAIT category owns a live window's cadence.
///
/// Nearest band centre among the calibrated gait categories, but only when the
/// cadence actually lands inside that band. A window between two bands, or
/// outside every calibrated band, belongs to NO gait category — it falls
/// through to the everyday gain rather than being forced into the nearest gait
/// band, because forcing it would apply a correction measured on a different
/// kind of movement.
StepCategory? gaitCategoryForCadence(
  double spm,
  List<StepCalibrationRun> runs,
) {
  if (!spm.isFinite || spm <= 0) return null;
  StepCategory? best;
  var bestDistance = double.infinity;
  for (final c in StepCategory.values) {
    final band = categoryBand(c, runs);
    if (band == null || !band.contains(spm)) continue;
    final distance = (spm - (band.minSpm + band.maxSpm) / 2).abs();
    if (distance < bestDistance) {
      bestDistance = distance;
      best = c;
    }
  }
  return best;
}

/// What a live window's raw count is finally credited as.
class StepCredit {
  const StepCredit({
    required this.creditedSteps,
    required this.rawSteps,
    required this.category,
    required this.gainApplied,
    required this.calibrated,
  });

  final int creditedSteps;
  final int rawSteps;

  /// The family the correction came from. Null only when nothing was applied.
  final StepCategory? category;

  /// The gain actually used — 1.0 when nothing was calibrated, so a caller can
  /// log "no correction applied" without a second lookup.
  final double gainApplied;

  /// False when the wearer has not calibrated this family: the window is
  /// credited EXACTLY as it is today. The feature must be invisible until the
  /// wearer has calibrated.
  final bool calibrated;
}

/// Apply the calibration to one live window.
///
/// The mapping is the whole policy:
///   1. a window whose cadence falls in a calibrated gait band uses that band's
///      gain (slow / brisk / jog);
///   2. every other window — including household arm work, which has no gait
///      cadence at all — uses the everyday gain;
///   3. anything uncalibrated is credited exactly as today, raw with gain 1.0.
///
/// Driving is NOT handled here. `lib/data/live_coverage_policy.dart` already
/// drops band credit that overlaps a phone-confirmed motionless hour unless the
/// span's own density looks like gait; the everyday gain only damps what
/// survives that rule.
StepCredit creditLiveSteps({
  required int rawSteps,
  required double cadenceSpm,
  required List<StepCalibrationRun> runs,
}) {
  if (rawSteps <= 0) {
    return StepCredit(
      creditedSteps: 0,
      rawSteps: rawSteps < 0 ? 0 : rawSteps,
      category: null,
      gainApplied: 1.0,
      calibrated: false,
    );
  }

  final gait = gaitCategoryForCadence(cadenceSpm, runs);

  // A cadence INSIDE the gait band that no calibrated family owns is a walk the
  // wearer has not calibrated — so it is credited EXACTLY as it is today.
  //
  // It must not fall through to the household gain. An earlier version did, on
  // the reasoning that a household gain is capped at 1.0 and so "can only damp".
  // Damping is not harmless: a wearer who calibrates only the household routine
  // would then have every real walk scaled to 5-14% of what the band counted,
  // which is a far worse error than the over-count the calibration exists to
  // fix. "Uncalibrated changes nothing" has to hold for the walk too.
  final inGaitBand =
      cadenceSpm >= kGaitCadenceMinSpm && cadenceSpm <= kGaitCadenceMaxSpm;
  if (gait == null && inGaitBand) {
    return StepCredit(
      creditedSteps: rawSteps,
      rawSteps: rawSteps,
      category: null,
      gainApplied: 1.0,
      calibrated: false,
    );
  }

  // Below the gait band there is no ambulation to protect — that is the space
  // the household family owns, and live_cadence.dart defines it as "a few steps
  // to the kettle inside an otherwise still minute" rather than walking. The
  // cost is written down rather than hidden: a genuine walk slower than
  // kGaitCadenceMinSpm is damped with the household movement, and the answer is
  // to calibrate the `slow` family, whose band would then own those minutes.
  final family = gait ?? StepCategory.everyday;

  final fit = fittedGain(family, runs);
  if (fit == null) {
    return StepCredit(
      creditedSteps: rawSteps,
      rawSteps: rawSteps,
      category: null,
      gainApplied: 1.0,
      calibrated: false,
    );
  }

  final credited = (rawSteps * fit.gain).round();
  // A gain below 1.0 must not be able to manufacture steps, and none may be
  // negative: the clamp mirrors `applyStepCalibration`'s.
  return StepCredit(
    creditedSteps:
        credited.clamp(0, (rawSteps * kGaitGainMax).ceil()).toInt(),
    rawSteps: rawSteps,
    category: family,
    gainApplied: fit.gain,
    calibrated: true,
  );
}

/// Credit one BANKED live run: the cadence is the run's own raw count over its
/// own sampled span, which is how `lib/ble/live_cadence.dart` already defines a
/// cadence ("a completed chunk is one minute, so its step count IS a
/// steps-per-minute reading").
///
/// The RAW count is what picks the category and the gain is applied once at the
/// end — the same "gate first, gain last" rule `live_cadence.dart` documents,
/// and for the same reason: a gain applied before the cadence test would stretch
/// the band by whatever the gain is.
StepCredit creditLiveRun({
  required int rawSteps,
  required int seconds,
  required List<StepCalibrationRun> runs,
}) {
  if (seconds <= 0) {
    // No measurable span, so no cadence, so no basis for a category. Leave the
    // count alone rather than letting it fall through to the everyday family,
    // which would damp a run we merely failed to measure.
    return StepCredit(
      creditedSteps: rawSteps < 0 ? 0 : rawSteps,
      rawSteps: rawSteps < 0 ? 0 : rawSteps,
      category: null,
      gainApplied: 1.0,
      calibrated: false,
    );
  }
  return creditLiveSteps(
    rawSteps: rawSteps,
    cadenceSpm: rawSteps * 60.0 / seconds,
    runs: runs,
  );
}

/// THE single entry point for the persistence path: what a banked run is worth.
///
/// [fallbackGain] is `ana.StepParams.gain`, the shipped trim, and it is used
/// ONLY when the wearer has calibrated nothing — so an uncalibrated app banks
/// exactly the numbers it banks today, to the digit.
///
/// When a family IS calibrated the calibrated gain REPLACES the shipped one
/// rather than multiplying into it. That distinction is not cosmetic:
/// `app_state.dart` records that applying the gain at both ends of this path
/// once "shipped a silent x1.23". There is exactly one factor per run.
int creditedStepsForRun({
  required int rawSteps,
  required int seconds,
  required List<StepCalibrationRun> runs,
  required double fallbackGain,
}) {
  final credit = creditLiveRun(rawSteps: rawSteps, seconds: seconds, runs: runs);
  if (!credit.calibrated) return (rawSteps * fallbackGain).round();
  return credit.creditedSteps;
}

/// How many steps a gait calibration asks the WEARER to count.
///
/// 100 is the smallest round number where the counting error stays well under
/// the bias being measured, and short enough that the routine still gets done.
const int kCalibrationTargetSteps = 100;

/// How long a household routine runs. Long enough that the phone's own pedometer
/// accumulates a meaningful count from the walking inside it, and that the
/// band's arm-work peaks accumulate enough to measure.
const int kCalibrationTargetSeconds = 180;

/// One calibration routine in progress: what the wearer does, what the strap
/// counts, and what independent reference backs it.
///
/// WHY THE LIVE BAND COUNT MAY NOT TERMINATE A GAIT RUN.
///
/// The obvious design is "count the steps as the wearer walks and stop at 100".
/// It calibrates nothing: the run would end when the COUNTER reached 100, so
/// [StepCalibrationRun.rawSteps] would be 100 by construction and every fitted
/// gain would be exactly 1.0 for every wearer, forever — a number that looks
/// like a calibration and is a tautology. A reference must be independent of the
/// instrument it calibrates. So:
///
///   * GAIT families — the WEARER counts. The band's live count is feedback on
///     the screen ("the band has seen 112 so far"), never the terminator, and
///     the wearer ends the run after counting [targetSteps].
///   * EVERYDAY — the PHONE is the reference, over the routine's own span, so
///     the run is timed ([targetSeconds]) and the phone must be carried.
///
/// The live count is still shown for gait, and the gap between it and the
/// target IS the measurement — 100 walked, 112 seen, gain 0.893. That is the
/// number the wearer came for; hiding it would hide the answer.
///
/// This class holds no clock: the caller supplies elapsed time, so the logic
/// stays testable and nothing here can disagree with a screen's own timer.
class CalibrationSession {
  CalibrationSession({
    required this.category,
    this.targetSteps = kCalibrationTargetSteps,
    this.targetSeconds = kCalibrationTargetSeconds,
  });

  final StepCategory category;

  /// Steps the wearer is asked to count. Gait families only.
  final int targetSteps;

  /// How long to keep a household routine going. Everyday only.
  final int targetSeconds;

  int _bandBaseline = 0;
  int _bandTotal = 0;
  int _startMs = 0;
  int _nowMs = 0;
  bool _started = false;
  int? _phoneSteps;
  double? _peakToPeakG;
  double? _confidence;
  bool _finished = false;

  /// The strap's RAW count for this ROUTINE — `pedometer()`'s count at the
  /// current observation minus the count when the routine began, pre-gain
  /// throughout, and the value that becomes the run's `rawSteps`.
  ///
  /// A DELTA, because a screen can only read the live session's cumulative
  /// counter: what a routine measured is the difference between where that
  /// counter stood at the start and where it stands now.
  int get bandRawSteps => _bandTotal - _bandBaseline;

  /// Seconds the routine's clock covered.
  ///
  /// The routine's OWN wall span, not a sampled span — the screen has no other
  /// clock, and a supervised routine is short and hand-started. A stalled link
  /// does not inflate this into a wrong cadence silently: the live path refuses
  /// to commit a window measuring under `kMinLiveSampleRateHz`, so a stall shows
  /// up as the band count standing still. A cadence that still lands outside
  /// 60-200 spm simply produces no gait band (see [categoryBand]), which costs
  /// the wearer nothing but that band.
  int get bandSeconds =>
      _started && _nowMs > _startMs ? (_nowMs - _startMs) ~/ 1000 : 0;

  /// The phone's count for the routine's window, or null when it has not been
  /// read (everyday refuses without it rather than fitting against nothing).
  int? get phoneSteps => _phoneSteps;

  /// Cadence the STRAP reports for the routine, in spm — its own reading, and
  /// the one [categoryBand] will later compare against. 0 until it can be
  /// measured, which is not a cadence.
  double get bandCadenceSpm =>
      bandSeconds <= 0 ? 0.0 : bandRawSteps * 60.0 / bandSeconds;

  /// 0..1 for the progress affordance.
  ///
  /// GAIT measures the BAND's progress, because that is the only progress
  /// anyone can compute live — and it is labelled as the band's count, not as
  /// the wearer's. EVERYDAY measures elapsed time, since it has no step target.
  double get progress {
    if (category.isGait) {
      if (targetSteps <= 0) return 0;
      final p = bandRawSteps / targetSteps;
      return p < 0 ? 0 : (p > 1 ? 1 : p);
    }
    if (targetSeconds <= 0) return 0;
    final p = bandSeconds / targetSeconds;
    return p < 0 ? 0 : (p > 1 ? 1 : p);
  }

  /// Begin the routine. [bandBaseline] is the live session's cumulative raw
  /// counter right now — everything the routine is credited with is measured
  /// from here, so a walk that happened before the wearer pressed start cannot
  /// land in their calibration.
  void start({required int bandBaseline, required int nowMs}) {
    if (_finished || _started) return;
    _started = true;
    _bandBaseline = bandBaseline < 0 ? 0 : bandBaseline;
    _bandTotal = _bandBaseline;
    _startMs = nowMs;
    _nowMs = nowMs;
  }

  /// The live session's cumulative raw counter, as the screen reads it. Never
  /// allowed to go backwards: the counter is reset when a session ends, and a
  /// routine that spans a reconnect must not be credited with a negative
  /// correction.
  void observe({required int bandTotal, required int nowMs, bool? linked}) {
    if (_finished || !_started || _held) return;
    // Only a drop counts: the counter restarts on reconnect and the steps
    // walked while down are never seen.
    if (linked == true) _sawLink = true;
    if (linked == false && _sawLink) _linkDropped = true;
    _bandTotal = bandTotal < _bandBaseline ? _bandBaseline : bandTotal;
    if (nowMs > _nowMs) _nowMs = nowMs;
  }

  bool _held = false;
  bool _sawLink = false;
  bool _linkDropped = false;

  /// Freeze the routine at the wearer's Done tap: the count and clock as of
  /// [nowMs], ignoring observations while the screen asks what they counted.
  /// Without it a dialog left open for ten seconds is added to the walk, and a
  /// slow but valid routine drops below the gait cadence range.
  void hold({required int bandTotal, required int nowMs}) {
    observe(bandTotal: bandTotal, nowMs: nowMs);
    _held = true;
  }

  /// The wearer cancelled the question and is still walking.
  void resume() => _held = false;

  /// The phone's count for this routine's window. Replaceable, because the
  /// screen re-reads it as the routine runs.
  void setPhoneSteps(int steps) {
    if (_finished) return;
    _phoneSteps = steps < 0 ? 0 : steps;
  }

  /// Drop the phone reference: the routine's final read failed, and an
  /// earlier read covers only part of it.
  void clearPhoneSteps() {
    if (_finished) return;
    _phoneSteps = null;
  }

  /// The live pedometer's own summary for the routine, when the caller has it.
  ///
  /// Stored, not judged: the fit does not read these. They are what lets the
  /// screen tell the wearer "your household movement was measurably less
  /// rhythmic than your walk" from a measurement instead of a guess. Omitted
  /// entirely when the caller never measured them — an absent feature is honest,
  /// a substituted 0.0 is not.
  void setBandFeatures({double? peakToPeakG, double? confidence}) {
    if (_finished) return;
    _peakToPeakG = peakToPeakG;
    _confidence = confidence;
  }



  /// May the wearer end the routine yet?
  ///
  /// A gate on EVIDENCE, not on the target: ending a gait run at zero strap
  /// steps produces a run the admissibility rules refuse anyway, and telling the
  /// wearer that before they press the button is kinder than a refusal after.
  bool get canFinish =>
      _started &&
      bandSeconds > 0 &&
      bandRawSteps > 0 &&
      // The household family has no step target, so its equivalent is the
      // routine's own duration: stopping it a third of the way through measures
      // a third of the movement and would be fitted as if it were all of it.
      (!category.referenceIsPhone || bandSeconds >= targetSeconds);

  /// Finish the routine and produce the run, or the reason there is none.
  ///
  /// Refusals here are about the ROUTINE and are surfaced to the wearer:
  /// "nothing was recorded" is a different message from "the phone was not
  /// carried", and neither is a silent no-op that leaves them believing their
  /// walk taught the app something.
  ///
  /// [countedSteps] is what the wearer says they counted, for a gait routine.
  /// The screen asks rather than assumes [targetSteps]: Done is live from the
  /// first band step, and a wearer who stops at 60 would otherwise be fitted
  /// as if they had walked 100 — a 1.67 gain that the clamps still accept.
  ({StepCalibrationRun? run, StepRunRejection? refusal, bool bandSilent})
      finish({int? countedSteps}) {
    _finished = true;
    if (_linkDropped) {
      return (
        run: null,
        refusal: StepRunRejection.linkDropped,
        bandSilent: false,
      );
    }
    if (!_started || bandSeconds <= 0 || bandRawSteps <= 0) {
      // No usable band signal at all. Not a [StepRunRejection] — that enum
      // judges a run that exists, and this one never happened.
      return (run: null, refusal: null, bandSilent: true);
    }
    if (category.referenceIsPhone && bandSeconds < targetSeconds) {
      // Raised HERE, not in [stepRunRejection]: a run does not know how long its
      // routine was asked to last, so that function could not judge this.
      return (
        run: null,
        refusal: StepRunRejection.routineTooShort,
        bandSilent: false,
      );
    }
    final run = StepCalibrationRun(
      category: category,
      reference: category.referenceIsPhone
          ? StepReference.phonePedometer
          : StepReference.wearerCount,
      // GAIT: the wearer's own count, which is the whole point of the routine.
      // EVERYDAY: the phone's count, and 0 when it was never read — which
      // [stepRunRejection] turns into `noReferenceSteps` rather than a fitted
      // 0.0 gain.
      expectedSteps: category.referenceIsPhone
          ? (_phoneSteps ?? 0)
          : (countedSteps ?? targetSteps),
      rawSteps: bandRawSteps,
      cadenceSpm: bandCadenceSpm,
      // Passed THROUGH, never defaulted: null here means the caller did not
      // measure them, which is a different claim from a measured zero.
      peakToPeakG: _peakToPeakG,
      confidence: _confidence,
    );
    return (run: run, refusal: stepRunRejection(run), bandSilent: false);
  }
}
