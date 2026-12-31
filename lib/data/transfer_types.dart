import 'dart:io';

/// What the first bytes of the picked file say it is.
enum ImportContainer {
  /// Plain text — decode and parse it.
  text,

  /// PKZIP. A WHOOP export, or a `.noopbak`.
  zip,

  /// A raw SQLite database (a `noop-backup.sqlite` extracted by hand, say).
  sqlite,

  /// gzip — not a container we unwrap, but worth naming precisely.
  gzip,

  /// Text, but UTF-16 rather than UTF-8 — re-savable by the user.
  utf16,

  /// Binary of some other kind.
  binary,
}

/// The [ImportFormatException] reasons that have a translated sentence.
enum ImportFault {
  /// Not a file any importer here reads.
  notAnExport,

  /// Incomplete or damaged.
  damaged,

  /// UTF-16 text; the detail is the file name.
  notUtf8,

  /// The right kind of file, holding nothing readable.
  noSamples,

  /// SQLite cannot read any table; the detail is the table names.
  corruptBackup,

  /// CSVs without WHOOP's columns; the detail is the columns found, or null.
  notWhoop,

  /// Rows skipped over unreadable dates; the detail is how many.
  badDates,
}

/// An import that failed for a reason the user can act on. Distinct from a
/// `FormatException` so the UI can show guidance rather than a byte offset.
class ImportFormatException implements Exception {
  const ImportFormatException(this.message, [this.fault, this.detail]);
  final String message;

  /// What went wrong, for a screen that says it in the app's language. Null
  /// has only the English [message].
  final ImportFault? fault;

  /// The value [fault]'s sentence needs, when it needs one.
  final Object? detail;
  @override
  String toString() => message;
}

/// Retrying another parser cannot fix an exhausted extraction budget.
class ImportStorageException extends ImportFormatException {
  const ImportStorageException(super.message);
}

/// Classify a file from its leading bytes. Pure — [head] is the first ~16 bytes.
///
/// Magic numbers: `PK\x03\x04` (and the empty/spanned variants `PK\x05\x06`,
/// `PK\x07\x08`) for ZIP; `SQLite format 3\x00` for SQLite; `\x1f\x8b` for gzip.
/// Everything else is called text unless it holds a NUL or a run of control
/// bytes, which no CSV export contains.
ImportContainer sniffImportContainer(List<int> head) {
  // UTF-16 (what Excel writes for "Unicode text") is full of NUL bytes and
  // would otherwise be called binary — technically true, useless to the user.
  if (head.length >= 2 &&
      ((head[0] == 0xFF && head[1] == 0xFE) ||
          (head[0] == 0xFE && head[1] == 0xFF))) {
    return ImportContainer.utf16;
  }
  if (head.length >= 4 &&
      head[0] == 0x50 &&
      head[1] == 0x4B &&
      (head[2] == 0x03 || head[2] == 0x05 || head[2] == 0x07)) {
    return ImportContainer.zip;
  }
  const sqliteMagic = 'SQLite format 3';
  if (head.length >= sqliteMagic.length &&
      String.fromCharCodes(head.take(sqliteMagic.length)) == sqliteMagic) {
    return ImportContainer.sqlite;
  }
  if (head.length >= 2 && head[0] == 0x1F && head[1] == 0x8B) {
    return ImportContainer.gzip;
  }
  for (final b in head) {
    // NUL, or a control byte that is not tab/LF/CR — not a CSV.
    if (b == 0x00 || (b < 0x09) || (b > 0x0D && b < 0x20)) {
      return ImportContainer.binary;
    }
  }
  return ImportContainer.text;
}

/// Read enough of [path] to classify it.
Future<ImportContainer> sniffFile(String path) async {
  final f = File(path);
  final raf = await f.open();
  try {
    return sniffImportContainer(await raf.read(16));
  } finally {
    await raf.close();
  }
}

