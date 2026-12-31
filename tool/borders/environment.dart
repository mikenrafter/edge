import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

bool isCI(Map<String, String> environment) =>
    environment.containsKey('CI') || environment.containsKey('GITHUB_ACTIONS');

String? analyzerCachePath(
  Map<String, String> environment, {
  Directory? root,
  String? dartVersion,
}) {
  if (environment['BORDER_ANALYZER_MEMORY_ONLY'] == '1') return null;
  final override = environment['BORDER_ANALYZER_CACHE'];
  if (override != null) return override.isEmpty ? null : override;
  if (isCI(environment)) return null;

  final key = analyzerStoreKey(root: root, dartVersion: dartVersion);
  if (key == null) return null;
  return p.join(
    (root ?? Directory.current).path,
    '.dart_tool',
    'border_analyzer_cache',
    key,
  );
}

String? analyzerStoreKey({Directory? root, String? dartVersion}) {
  final project = (root ?? Directory.current).path;
  final tool = p.join(project, '.dart_tool');
  final lock = File(p.join(project, 'pubspec.lock'));
  final config = File(p.join(tool, 'package_config.json'));
  // Standalone fixtures can lack a lock or package configuration.
  if (!lock.existsSync() || !config.existsSync()) return null;
  final packages = jsonDecode(config.readAsStringSync()) as Map;
  // Platform.version includes the runtime's OS and architecture. Within
  // this partition the analyzer keys each record by its own inputs.
  final key = sha256.convert([
    ...utf8.encode(
      jsonEncode([packages['flutterVersion'], dartVersion ?? Platform.version]),
    ),
    ...lock.readAsBytesSync(),
  ]);
  return key.toString();
}

// Only the default cache has sibling partitions owned by this worktree.
void pruneOldPartitions(String current) {
  final active = Directory(current);
  final parent = active.parent;
  if (!active.existsSync() || FileSystemEntity.isLinkSync(parent.path)) return;
  final digest = RegExp(r'^[0-9a-f]{64}$');
  for (final entry in parent.listSync(followLinks: false)) {
    if (entry is Directory &&
        entry.path != current &&
        digest.hasMatch(p.basename(entry.path))) {
      entry.deleteSync(recursive: true);
    }
  }
}
