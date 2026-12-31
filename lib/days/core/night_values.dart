/// The comparisons read stored values only. A missing night has no entry.
typedef NightValues = ({
  Map<String, Map<String, double>> series,
  Set<String> imported,
});

enum NightComparison {
  air(['rhr', 'rmssd']),
  quit(['rhr', 'rmssd', 'tst_min']);

  const NightComparison(this.keys);
  final List<String> keys;
}

typedef ReadNights = Future<NightValues> Function(
  NightComparison comparison,
  String? from,
);
