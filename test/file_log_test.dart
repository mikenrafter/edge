import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/sync/file_log.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _SlowPaths extends PathProviderPlatform {
  _SlowPaths(this.docs);
  final String docs;
  @override
  Future<String?> getApplicationDocumentsPath() async {
    await Future<void>.delayed(const Duration(milliseconds: 50));
    return docs;
  }
}

/// A phone's two folders. [external] throws where the platform has none.
class _PhonePaths extends PathProviderPlatform {
  _PhonePaths({required this.external});
  final String? Function() external;
  @override
  Future<String?> getExternalStoragePath() async => external();
  @override
  Future<String?> getApplicationDocumentsPath() async => '/documents';
}

void main() {
  Future<String> folder(
    String? Function() external, {
    required bool onAndroid,
  }) {
    PathProviderPlatform.instance = _PhonePaths(external: external);
    return FileLog.directory(onAndroid: onAndroid);
  }

  test('Android logs where adb can pull, and in documents without it', () async {
    expect(await folder(() => '/external', onAndroid: true), '/external');
    expect(await folder(() => null, onAndroid: true), '/documents');
  });

  test('iOS never asks for the external folder', () async {
    expect(
      await folder(() => throw UnsupportedError('iOS'), onAndroid: false),
      '/documents',
    );
  });

  test('lines written while the log dir resolves are not dropped', () async {
    final dir = await Directory.systemTemp.createTemp('openstrap_filelog_');
    addTearDown(() => dir.delete(recursive: true));
    PathProviderPlatform.instance = _SlowPaths(dir.path);

    await Future.wait([for (var i = 0; i < 20; i++) FileLog.write('line $i')]);

    final lines = await File('${dir.path}/openstrap_sync.log').readAsLines();
    expect(lines, [for (var i = 0; i < 20; i++) 'line $i']);

    // Lines already queued must not land after the clear.
    await File('${dir.path}/openstrap_sync.log.1').writeAsString('older');
    unawaited(FileLog.write('queued'));
    await FileLog.clear();
    await FileLog.write('after');
    expect(await File('${dir.path}/openstrap_sync.log').readAsLines(),
        ['after']);
    expect(
        await File('${dir.path}/openstrap_sync.log.1').exists(), isFalse);
  });
}
