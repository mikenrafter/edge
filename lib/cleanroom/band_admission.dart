/// The Cleanroom app approves one explicitly selected Bluetooth ID at a time.
final class BandAdmission {
  BandAdmission(Iterable<String> blockedKeywords)
    : blockedKeywords = Set.unmodifiable(
        blockedKeywords
            .map((keyword) => keyword.trim().toLowerCase())
            .where((keyword) => keyword.isNotEmpty),
      );

  static const defaultBlockedKeywords = ['whoopy cushion'];

  final Set<String> blockedKeywords;
  String? _approvedId;

  bool blocksName(String name) {
    final normalized = name.toLowerCase();
    return blockedKeywords.any(normalized.contains);
  }

  bool allows(String remoteId, Iterable<String> names) {
    return remoteId == _approvedId && _usableNames(names);
  }

  bool approve(String remoteId, Iterable<String> names) {
    if (remoteId.trim().isEmpty || !_usableNames(names)) return false;
    _approvedId = remoteId;
    return true;
  }

  void clearApproval() => _approvedId = null;

  bool _usableNames(Iterable<String> names) {
    return names.any((name) => name.trim().isNotEmpty) &&
        !names.any(blocksName);
  }
}
