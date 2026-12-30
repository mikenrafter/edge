/// Compatibility entry point for the full check. The checker itself owns
/// local timing and always finishes the verdict before applying its limit.
library;

import 'dart:convert';
import 'dart:io';

const fullCheckArgs = [
  '--lib',
  'lib',
  '--baseline',
  'test/guards/import_baseline.json',
  '--json',
];

// dart run can prepend one or more build-hook notices without a newline.
String withoutHooks(String text) =>
    text.replaceFirst(RegExp(r'^(Running build hooks\.\.\.)+'), '');

bool cleanReport(String text) {
  final json = withoutHooks(text);
  try {
    return switch (jsonDecode(json)) {
      {"violations": []} => true,
      _ => false,
    };
  } on FormatException {
    return false;
  }
}

typedef CheckerProcess =
    Future<({int status, String output})> Function(
      List<String> args,
      void Function(String) diagnostic,
    );

/// Inherit the caller's working directory and analyzer store unchanged.
Future<({int status, String output})> launchChecker(
  List<String> args,
  void Function(String) diagnostic,
) async {
  final child = await Process.start(Platform.resolvedExecutable, [
    'run',
    'tool/check_borders.dart',
    ...args,
  ]);
  final (status, output, _) = await (
    child.exitCode,
    child.stdout.transform(utf8.decoder).join(),
    child.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .forEach(diagnostic),
  ).wait;
  return (status: status, output: output);
}

Future<void> main(List<String> args) async {
  exitCode = 2;
  final child = await launchChecker(
    args.isEmpty ? fullCheckArgs : args,
    stderr.writeln,
  );
  stdout.write(child.output);
  if (child.status == 0 &&
      !args.contains('--help') &&
      !cleanReport(child.output)) {
    stderr.writeln('[borders] missing or invalid clean JSON report');
    return;
  }
  exitCode = child.status;
}
