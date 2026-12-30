import 'dart:convert';
import 'dart:typed_data';

import 'package:analyzer/src/dart/analysis/byte_store.dart';
import 'package:collection/collection.dart';
import 'package:crypto/crypto.dart';

/// Only restore from a trusted writer. FileByteStore checks a payload's
/// checksum, but accepts intact bytes moved under another key. Bind both
/// together and treat a damaged or misplaced record as a cache miss.
class SummaryStore extends MemoryByteStore {
  SummaryStore(this._disk);

  final ByteStore _disk;
  static const _digestLength = 32; // SHA-256, in bytes.

  @override
  Uint8List? get(String key) {
    final known = super.get(key);
    if (known != null) return known;
    final record = _disk.get(key);
    if (record == null || record.length < _digestLength) return null;
    final data = Uint8List.sublistView(record, _digestLength);
    final digest = Uint8List.sublistView(record, 0, _digestLength);
    if (!const ListEquality<int>().equals(digest, _digest(key, data))) {
      return null;
    }
    return super.putGet(key, data);
  }

  @override
  Uint8List putGet(String key, Uint8List bytes) {
    final digest = _digest(key, bytes);
    final record = Uint8List(digest.length + bytes.length)
      ..setAll(0, digest)
      ..setAll(digest.length, bytes);
    _disk.putGet(key, record);
    return super.putGet(key, bytes);
  }

  List<int> _digest(String key, Uint8List bytes) {
    final payload = BytesBuilder(copy: false)
      ..add(utf8.encode('$key\x00'))
      ..add(bytes);
    return sha256.convert(payload.takeBytes()).bytes;
  }
}
