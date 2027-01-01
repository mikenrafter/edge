import 'dart:io';

import '../../tool/borders/engine.dart';
import '../../tool/borders/fast_edges.dart';

/// The fixtures supply only changed units. Their imports may point back
/// into the real tree, unlike a production scan, which must be complete.
Map<String, SourceFile> edgeFixture(Map<String, String> sources) {
  final root = Directory.systemTemp.createTempSync('edge-fixture-');
  try {
    for (final entry in sources.entries) {
      File('${root.path}/${entry.key}')
        ..createSync(recursive: true)
        ..writeAsStringSync(entry.value);
    }
    return scanEdges(root: root.path, fixture: true);
  } finally {
    root.deleteSync(recursive: true);
  }
}
