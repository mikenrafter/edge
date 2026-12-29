import 'dart:io';

import '../../tool/borders/engine.dart';
import '../../tool/borders/resolved.dart';
import '../../tool/borders/main_entries.dart';

Future<List<BorderViolation>> checkEntries(
  Map<String, String> sources, {
  Set<String> baseline = const {},
  BorderPin? pin,
  List<MainEntry> entries = const [],
  (String, String)? link,
}) async {
  final root = await Directory.systemTemp.createTemp('main-entry-');
  try {
    for (final file in sources.entries) {
      File('${root.path}/${file.key}')
        ..createSync(recursive: true)
        ..writeAsStringSync(file.value);
    }
    if (link != null) {
      Link('${root.path}/${link.$1}').createSync(link.$2);
    }
    final files = await resolveDirectory('${root.path}/lib');
    return BorderEngine.resolved(
      files,
      entries: entries,
      baseline: baseline,
      pin: pin ?? BorderPin(baseline),
    ).check();
  } finally {
    await root.delete(recursive: true);
  }
}
