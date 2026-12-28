import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'core/numbers.dart';
import 'core/restore_copy.dart';

Future<CopyAvailability> copyAvailability(
  String path, {
  bool locked = false,
}) async {
  if (locked) return CopyAvailability.unknown;
  final reader = await File(path).open();
  List<int> header;
  try {
    header = await reader.read(4);
  } finally {
    await reader.close();
  }
  if (header.length >= 2 && header[0] == 0x50 && header[1] == 0x4b) {
    final archive = ZipDecoder().decodeBytes(await File(path).readAsBytes());
    final files = archive.files
        .where(
          (f) =>
              f.isFile &&
              (f.name.endsWith('.db') || f.name.endsWith('.sqlite')),
        )
        .toList();
    if (files.length != 1 || files.single.content.length < 100) {
      return CopyAvailability.unknown;
    }
    final bytes = Uint8List.fromList(files.single.content);
    if (String.fromCharCodes(bytes.sublist(0, 16)) != 'SQLite format 3\u0000') {
      return CopyAvailability.unknown;
    }
    return ByteData.sublistView(bytes).getUint32(60, Endian.big) >
            kStoreSchemaVersion
        ? CopyAvailability.newer
        : CopyAvailability.opensHere;
  }
  return plainCopyAvailability(path);
}
