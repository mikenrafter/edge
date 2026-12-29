/// What a served number is. Ours collapses A and B (the method says which
/// resolution it came from); device is the wearable's own value, labelled;
/// estimated only where the device gives nothing; unavailable says why.
enum MetricClass { ours, device, estimated, unavailable }

/// Facts about one metric before pairing. Compute owns the class precedence.
typedef SlotMetric = ({MetricClass cls, bool provisional});

/// A device can have an empty column. Null means it has no column at all.
typedef SlotColumn = Map<String, SlotMetric>;
