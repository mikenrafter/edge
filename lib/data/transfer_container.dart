// Streaming gzip extraction and verification, shared by import and restore.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;

import 'disk_space.dart' show freeDiskBytes;
import 'storage_operation.dart' show withStorageOperation;
import 'transfer_types.dart';

const int _kFallbackInflatedBytes = 2 * 1024 * 1024 * 1024;
const int _kInflateReserveBytes = 512 * 1024 * 1024;

/// A gzip's ISIZE wraps at 4 GiB, so it cannot budget extraction. The old
/// fixed 2 GiB limit also rejected our own 5.5 GB backups (#1031). Leave at
/// least half the available space for the subsequent merge and its journal,
/// and at least 512 MiB for the rest of the app. This is extraction headroom,
/// not a guarantee that the merge will fit. Unknown capacity retains the
/// conservative fallback rather than allowing unbounded disk consumption.
@visibleForTesting
int gzipInflateByteLimit(int? freeBytes) => freeBytes == null
    ? _kFallbackInflatedBytes
    : math.max(
        0,
        math.min(freeBytes ~/ 2, freeBytes - _kInflateReserveBytes),
      );

/// Inflate a gzip file into [dir] and return the path, or null if [path] is not
/// gzip.
///
/// STREAMED with a running ceiling rather than decoded in memory. A gzip
/// declares nothing about its output size, so the only way to refuse a
/// pathological one is to count bytes as they land and stop — and the file this
/// most often is (a full database backup) is exactly the size that must never
/// be buffered twice.
///
/// VERIFIED against the gzip trailer, which the decoder alone does not get to.
/// A gzip ends with a CRC32 and an ISIZE over the uncompressed bytes, and zlib
/// does check them — but only on reaching the end of the stream. A stream that
/// simply STOPS never gets there, and Dart's decoder returns whatever it
/// managed to inflate without raising. So a backup truncated to 99.9% inflated
/// cleanly, sniffed as SQLite, merged, and reported success one row short of
/// what the user was restoring; a half-synced iCloud or Nextcloud copy is
/// exactly the case restore exists for. Cuts between 50% and 99% were caught
/// only incidentally, by sqlite, and surfaced as a raw ffi exception rather
/// than something a user could act on. Reading the trailer off the file instead
/// of waiting for the decoder to reach it catches every cut at the container,
/// where the message can name what is wrong.
///
/// Single-member gzip only, which is what every writer in this app produces.
/// Concatenated members would carry a trailer per member and be rejected here.
///
/// The caller owns [dir] and the file inside it.
Future<String?> inflateGzip(String path, Directory dir) =>
    withStorageOperation(() => _inflateGzip(path, dir));

Future<String?> _inflateGzip(String path, Directory dir) async {
  if (await sniffFile(path) != ImportContainer.gzip) return null;

  var base = p.basename(path);
  if (base.toLowerCase().endsWith('.gz')) {
    base = base.substring(0, base.length - 3);
  }
  if (base.isEmpty) base = 'inflated';
  final destPath = p.join(dir.path, base);
  final freeBytes = await freeDiskBytes(path: dir.path);
  final maxBytes = gzipInflateByteLimit(freeBytes);
  if (maxBytes == 0) throw _gzipNeedsSpace(path);
  final sink = File(destPath).openWrite();
  var written = 0;
  var crc = 0;
  // COUNT INSIDE A TRANSFORMER, then `pipe`. The obvious `await for (…)
  // sink.add(chunk)` reads as streaming but is not: `IOSink.add` queues without
  // back-pressure, so an inflate that outruns the disk buffers the ENTIRE
  // inflated database in memory — the 256 MB-heap OOM this file's header is
  // about, reintroduced by the code meant to avoid it. `pipe` goes through
  // `addStream`, which pauses the source while a write is in flight, and the
  // transformer propagates that pause upstream to the decoder.
  final counted = StreamTransformer<List<int>, List<int>>.fromHandlers(
    handleData: (chunk, out) {
      written += chunk.length;
      if (written > maxBytes) {
        out.addError(
          freeBytes == null
              ? ImportStorageException(
                  'Could not check available storage for '
                  '“${p.basename(path)}”, so unpacking stopped at the '
                  '2 GiB safety limit. Try again, or unpack the file on '
                  'another device and import the uncompressed file.',
                )
              : _gzipNeedsSpace(path),
        );
        out.close();
        return;
      }
      // Folded into the same pass as the ceiling: the inflated bytes are only
      // in memory here, and re-reading the restored file to checksum it would
      // double the I/O on a multi-hundred-MB backup.
      crc = getCrc32(chunk, crc);
      out.add(chunk);
    },
  );
  try {
    await File(path).openRead().transform(gzip.decoder).transform(counted).pipe(sink);
    await _checkGzipTrailer(path, written: written, crc: crc);
  } catch (e) {
    try {
      await sink.close();
    } catch (_) {}
    try {
      final partial = File(destPath);
      if (await partial.exists()) await partial.delete();
    } catch (_) {}
    if (e is ImportFormatException) rethrow;
    if (e is FileSystemException && e.osError?.errorCode == 28) {
      throw _gzipNeedsSpace(path);
    }
    throw ImportFormatException(
      'Could not read “${p.basename(path)}” as a gzip archive: $e',
      ImportFault.damaged,
    );
  }
  return destPath;
}

ImportStorageException _gzipNeedsSpace(String path) => ImportStorageException(
  'Not enough free storage to unpack “${p.basename(path)}” safely. '
  'Free up space on this device and try again; restoring also needs room '
  'for the imported database and temporary files.',
);

/// Compare the gzip trailer of [path] against what actually came out of the
/// decoder, and throw [ImportFormatException] when they disagree.
///
/// The last eight bytes of a gzip member are CRC32 then ISIZE, both
/// little-endian over the UNCOMPRESSED data, ISIZE modulo 2^32. Either one
/// mismatching means the file we read is not the file that was written — the
/// usual cause being a copy that was still syncing.
Future<void> _checkGzipTrailer(
  String path, {
  required int written,
  required int crc,
}) async {
  final file = File(path);
  final length = await file.length();
  // 10-byte header + 2-byte empty deflate block + 8-byte trailer is the
  // smallest possible gzip; anything shorter lost its trailer outright.
  if (length < 18) throw _gzipTruncated(path);

  final raf = await file.open();
  final Uint8List trailer;
  try {
    await raf.setPosition(length - 8);
    trailer = await raf.read(8);
  } finally {
    await raf.close();
  }
  if (trailer.length != 8) throw _gzipTruncated(path);

  final expectedCrc =
      trailer[0] | trailer[1] << 8 | trailer[2] << 16 | trailer[3] << 24;
  final expectedSize =
      trailer[4] | trailer[5] << 8 | trailer[6] << 16 | trailer[7] << 24;
  if (written % 0x100000000 != expectedSize || crc != expectedCrc) {
    throw _gzipTruncated(path);
  }
}

ImportFormatException _gzipTruncated(String path) => ImportFormatException(
  '“${p.basename(path)}” is incomplete or damaged — the compressed data does '
  'not match the checksum stored in the file. If it came from a cloud folder, '
  'wait for it to finish downloading, or export it again.',
  ImportFault.damaged,
);

