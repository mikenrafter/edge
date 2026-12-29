/// MACHINE-READABLE "a required input was missing" note — the same
/// `key:field=value` grammar as `need_baseline:have=H,need=N` (models/metric.dart
/// parses that one) and analytics' `unknown_device_family:id=…`. One grammar,
/// one parser per key; never a second format.
///
/// [name] is the INPUT that was absent, never the metric that wanted it. A
/// screen has to be able to say what to do about it, and "calories" is not an
/// action. [have]/[need] are added when the input is countable and merely short
/// (beats, minutes), so the copy can say how short.
///
/// Deliberately NOT `need_baseline:` — `needMessageFromNote` turns that one into
/// "Need N more nights", which is a lie about a missing profile field or a thin
/// beat series. A key it does not recognise renders as "we do not know", which
/// is the honest floor.
String needInputNote(String name, {num? have, num? need}) =>
    'need_input:name=$name'
    '${have == null || need == null ? '' : ',have=$have,need=$need'}';

/// Why skin-temp z is absent. [nightHasTemp] is true when tonight's temperature
/// was recorded, false when it was not, null when that cannot be told.
///
/// A thin baseline is a baseline shortage. With enough baseline nights the
/// reason is about tonight: no temperature at all (a gen4 night with @68 but no
/// @72 candidate) is a missing INPUT; a recorded night that still has no z, or
/// one we cannot read, is honestly unattributed, never a "need more nights".
String skinTempAbsentNote({required int have, required bool? nightHasTemp}) {
  if (have < 3) return 'need_baseline:have=$have,need=3';
  if (nightHasTemp == false) return needInputNote('skin_temp');
  return kUnknownAbsenceNote;
}

/// The note for an absence we cannot attribute. Honest; a plausible guess is
/// not. Anything that renders a reason must be able to reach this.
const String kUnknownAbsenceNote = 'unknown_cause';
