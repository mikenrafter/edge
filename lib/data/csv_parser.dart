/// RFC 4180 reader: fields may be quoted, quoted fields may contain commas,
/// newlines and doubled quotes. Returns one list of fields per record.
///
/// Written out rather than pulled from a package because the writing half is
/// also six lines in this repo (`csvField`), and a reader that disagrees with
/// its own writer is the actual risk here. THE one CSV reader in lib/ —
/// whoop_import reads through it too (its old line-based reader broke on
/// quoted embedded newlines).
///
/// [startLines], when given, is filled with the 1-based physical line each
/// record starts on (a record with a quoted newline spans several lines).
List<List<String>> parseCsv(String text, {List<int>? startLines}) {
  var line = 1;
  final records = <List<String>>[];
  var fields = <String>[];
  final field = StringBuffer();
  var quoted = false;
  var sawAny = false;
  var recordLine = 1;

  void endField() {
    fields.add(field.toString());
    field.clear();
    sawAny = true;
  }

  void endRecord() {
    startLines?.add(recordLine);
    recordLine = line;
    endField();
    records.add(fields);
    fields = <String>[];
    sawAny = false;
  }

  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (quoted) {
      if (c == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          field.write('"');
          i++;
        } else {
          quoted = false;
        }
      } else {
        if (c == '\n' || (c == '\r' && !(i + 1 < text.length && text[i + 1] == '\n'))) {
          line++;
        }
        field.write(c);
      }
      continue;
    }
    switch (c) {
      case '"':
        quoted = true;
        sawAny = true;
      case ',':
        endField();
      case '\r':
        // CRLF and lone CR (legacy Mac CSV) both end the record.
        if (i + 1 < text.length && text[i + 1] == '\n') i++;
        line++;
        endRecord();
      case '\n':
        line++;
        endRecord();
      default:
        field.write(c);
        sawAny = true;
    }
  }
  // A trailing newline must not manufacture an empty final record.
  if (sawAny || field.isNotEmpty || fields.isNotEmpty) endRecord();
  return records;
}

