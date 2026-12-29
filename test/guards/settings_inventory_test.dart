import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Exercise the installed analyzer plugin with resolved package imports and
// real parts. The old opener in data/db.dart cannot lend its permission to
// a new file, even when that file belongs to the same Dart library.
void main() {
  final expected = <String, Set<String>>{};
  final found = <String>{};
  final errors = <String>[];
  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('edge-settings-');
    addTearDown(() => dir.delete(recursive: true));
    void write(String path, String text) {
      File('${dir.path}/$path')
        ..createSync(recursive: true)
        ..writeAsStringSync(text);
      final lines = text.split('\n');
      for (var i = 0; i < lines.length; i++) {
        final group = lines[i].split('// reject:');
        if (group.length == 2) {
          (expected[group.last] ??= {}).add('$path:${i + 1}');
        }
      }
    }

    final plugin = Directory('tool/storage_rules').absolute.path;
    write('pubspec.yaml', '''
name: settings_probe
environment:
  sdk: ^3.11.4
dependencies:
  shared_preferences: 2.5.5
''');
    write('analysis_options.yaml', '''
plugins:
  edge_storage_rules:
    path: $plugin
''');
    for (final name in ['settings', 'files']) {
      final path = 'lib/store/core/$name.dart';
      if (File(path).existsSync()) write(path, File(path).readAsStringSync());
    }
    write('lib/data/db.dart', r"""
import 'package:shared_preferences/shared_preferences.dart' as pref;
part 'fresh.dart';
void original(){ pref.SharedPreferences.getInstance(); }
""");
    write('lib/data/fresh.dart', r"""
part of 'db.dart';
void extra(){
  pref.SharedPreferences.getInstance(); // reject:open
  final call = pref.SharedPreferences.getInstance; // reject:open
  call();
}
""");
    write('lib/gestures/gesture_settings.dart', r"""
import 'package:shared_preferences/shared_preferences.dart';
void retired(){SharedPreferences.getInstance();} // reject:open
""");
    write('lib/more.dart', r"""
import 'dart:io' as io;
import 'package:shared_preferences/shared_preferences.dart' as sp;
typedef Alias=sp.SharedPreferences;
class Other {void create(){} static void getInstance(){}}
void probe(Alias prefs,String key){
  Alias.getInstance(); // reject:open
  final open=sp.SharedPreferences.getInstance; // reject:open
  open();
  Other.getInstance();
  const known='theme_choice';
  prefs.setString(known,'dark');
  prefs.setString('paired_serial','synthetic');
  prefs.setBool('nudge.test.dismissed',true);
  const bad='unknown_key';
  prefs.setBool(bad,true); // reject:key
  prefs..setString('bad.key','x'); // reject:key
  prefs.setString('arbitrary.$key','x'); // reject:key
  prefs.setInt(key,42); // reject:key
  final writer=prefs.setString; // reject:key
  writer(known,'dark');
  io.Directory('unknown').create(); // reject:folder
  io.Directory('unknown')..createSync(); // reject:folder
  io.Directory.systemTemp.createTemp('x'); // reject:folder
  final temporary = io.Directory.systemTemp.createTempSync; // reject:folder
  temporary();
  io.File('f').create();
  Other().create();
}
""");
    write('lib/data/auto_backup.dart', r"""
import 'dart:io';
void backup(String root) {
  final dir=Directory('$root/unlisted');
  dir.create(recursive:true); // reject:folder
}
""");
    Future<ProcessResult> run(String exe, List<String> args) =>
        Process.run(exe, args, workingDirectory: dir.path);
    final pub = await run('flutter', ['pub', 'get', '--offline']);
    if (pub.exitCode != 0) fail('${pub.stdout}\n${pub.stderr}');
    final result = await run('dart', ['analyze', '--format=machine']);
    for (final line in const LineSplitter().convert(result.stdout as String)) {
      final fields = line.split('|');
      if (fields.length < 5) continue;
      if (fields[2].toLowerCase().endsWith('settings_inventory')) {
        found.add('${fields[3].substring(dir.path.length + 1)}:${fields[4]}');
      } else if (fields.first == 'ERROR' || fields.first == 'WARNING') {
        errors.add(line);
      }
    }
    if (result.exitCode != 0 && found.isEmpty && errors.isEmpty) {
      fail('${result.stdout} ${result.stderr}');
    }
  });
  for (final (group, name) in [
    ('open', 'preference_openers_only_shrink'),
    ('key', 'all_stored_keys_are_described'),
    ('folder', 'all_created_folders_are_described'),
  ]) {
    test(name, () {
      expect(expected[group], isNotEmpty);
      expect(found, containsAll(expected[group]!));
      expect(
        found.difference(expected.values.expand((x) => x).toSet()),
        isEmpty,
      );
      expect(errors, isEmpty);
    });
  }
}
