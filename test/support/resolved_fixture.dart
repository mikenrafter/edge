import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import '../../tool/borders/check.dart';

Future<void> checkResolvedFixture(
  Map<String, String> files,
  bool bad, {
  Object baseline = const [],
  Object? pinned,
  String? link,
  String? rule,
  String? from,
  String? to,
  String? reason,
}) async {
  final root = await Directory.systemTemp.createTemp('resolved-border-');
  try {
    for (final e in files.entries) {
      final f = File('${root.path}/lib/${e.key}');
      f.parent.createSync(recursive: true);
      f.writeAsStringSync(e.value);
    }
    if (link != null) {
      Link(
        '${root.path}/lib/data/bridge.dart',
      ).createSync('${root.path}/lib/data/$link');
    }
    final b = File('${root.path}/baseline.json')
      ..writeAsStringSync(jsonEncode(baseline));
    final p = pinned == null
        ? null
        : (File('${root.path}/pinned.json')
            ..writeAsStringSync(jsonEncode(pinned)));
    final result = await Future.sync(
      () => checkDirectory('${root.path}/lib', b.path, pinnedFile: p?.path),
    );
    expect(
      result.violations.isNotEmpty,
      bad,
      reason: jsonEncode(result.toJson()),
    );
    if (rule != null || from != null || to != null || reason != null) {
      expect(
        result.violations.any(
          (v) =>
              (rule == null || v.rule == rule) &&
              (from == null || v.from == from) &&
              (to == null || v.to == to) &&
              (reason == null || v.reason == reason),
        ),
        isTrue,
        reason: jsonEncode(result.toJson()),
      );
    }
  } finally {
    await root.delete(recursive: true);
  }
}
