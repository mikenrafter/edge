import 'dart:io';

import '../../tool/borders/engine.dart';
import '../../tool/borders/resolved.dart';

Future<List<BorderViolation>> checkEntries(
  Map<String, String> sources, {
  Set<String> baseline = const {},
  BorderPin? pin,
}) async {
  final root = await Directory.systemTemp.createTemp('main-entry-');
  try {
    for (final file in sources.entries) {
      File('${root.path}/${file.key}')
        ..createSync(recursive: true)
        ..writeAsStringSync(file.value);
    }
    final files = await resolveDirectory('${root.path}/lib');
    return BorderEngine.resolved(
      files,
      baseline: baseline,
      pin: pin ?? BorderPin(baseline),
    ).check();
  } finally {
    await root.delete(recursive: true);
  }
}
