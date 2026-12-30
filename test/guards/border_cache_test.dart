import 'dart:typed_data';

import 'package:analyzer/src/dart/analysis/byte_store.dart';
import 'package:flutter_test/flutter_test.dart';
import '../../tool/borders/summary_store.dart';

void main() {
  test('restored bytes must belong to this exact analyzer key', () {
    final disk = MemoryByteStore();
    final bytes = Uint8List.fromList([1, 2, 3]);
    SummaryStore(disk).putGet('old.linked', bytes);
    expect(SummaryStore(disk).get('old.linked'), bytes);

    // A different, valid record can pass the backing store's checksum.
    disk.putGet('new.linked', disk.get('old.linked')!);
    expect(SummaryStore(disk).get('new.linked'), isNull);
    disk.putGet('old', disk.get('old.linked')!);
    expect(SummaryStore(disk).get('old'), isNull);
  });

  test('missing, truncated and corrupt summaries are misses', () {
    final disk = MemoryByteStore();
    const key = 'unit.unlinked2';
    expect(SummaryStore(disk).get(key), isNull);
    SummaryStore(disk).putGet(key, Uint8List.fromList([1, 2, 3]));
    final saved = disk.get(key)!;
    saved.last ^= 1;
    expect(SummaryStore(disk).get(key), isNull);
    disk.putGet(key, Uint8List(2));
    expect(SummaryStore(disk).get(key), isNull);
  });
}
