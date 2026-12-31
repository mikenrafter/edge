import '../store/core/transaction_scope.dart';
import '../store/core/settings.dart' show defaultBatteryAlertPercent, kPrefsNotBackedUp, expectedPrefType, declaredSettings, StoredSetting;
export '../store/core/settings.dart'
    show kPrefsNotBackedUp, kPrefTypes, kPrefTypeFamilies, expectedPrefType;
// Settings carried by full exports. These tables exist only in the copy;
// the live schema and database restore table list never include them.
import 'dart:collection';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';
import 'dart:math' show min;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../platform/coach_defaults.dart' show kDefaultCoachBaseUrl;

import 'storage_operation.dart';

part 'backup_sounds.dart';

const Map<String, String> kSecretsNotBackedUp = {
  'lib/coach/coach_config.dart': 'coach API key is a credential in secure '
      'storage; a missing key is reported for re-entry after import',
  'lib/coach/coach_chatgpt.dart': 'ChatGPT access and refresh tokens stay in '
      'secure storage; sign in again on the new phone',
  'lib/ble/pairing_key_store.dart': 'Mi Band and Oura pairing keys are '
      'credentials; pair the band or ring again on this phone',
  'lib/ble/adapters/helio_strap.dart': 'Helio strap auth key is a credential '
      'read from secure storage; enter the key again on this phone',
  'lib/ble/helio_strap_link.dart': 'Helio strap auth key is a credential; '
      'pair the strap again on this phone',
  'lib/integrations/intervals_icu.dart': 'intervals.icu token or API key is a '
      'credential; connect again on the new phone',
  'lib/integrations/hue.dart': 'Hue bridge link key and certificate pin are '
      'credentials for one bridge; link the bridge again on the new phone',
};

/// The app root reloads presentation controllers after AppState adopts prefs.
final settingsRestoredSignal = ValueNotifier<int>(0);

/// Public counts contain only local feature names. No row keys, values,
/// filenames or installation identifiers are taken from the source.
final class RestoreReport {
  const RestoreReport({
    this.restored = const {},
    this.snapshotMs,
    this.latestDeleteMs,
    this.markersComplete = true,
    this.hasUnreadableMarkers = false,
    this.unreadable = 0,
    this.erasedAgain = 0,
    this.missingFiles = const [],
    this.filesOmitted,
    this.sounds = const {},
  });

  final Map<String, int> restored;
  final int? snapshotMs, latestDeleteMs;
  final bool markersComplete, hasUnreadableMarkers;
  final int unreadable, erasedAgain;
  final List<String> missingFiles;
  final bool? filesOmitted;
  final Map<String, SoundStatus> sounds;

  // A tie does not prove a recreation. An undated copy cannot establish
  // when it was taken, even if the filesystem supplies a modification time.
  bool? olderThanLastDelete([int? lastDelete]) {
    final snapshot = snapshotMs;
    if (snapshot == null || !markersComplete) return null;
    final recorded = latestDeleteMs;
    return (recorded != null && snapshot <= recorded) ||
        (lastDelete != null && snapshot <= lastDelete);
  }

  bool mayShowPrivateWords([int? lastDelete]) =>
      !hasUnreadableMarkers && olderThanLastDelete(lastDelete) == false;
}

/// Keeps the existing row-count API while reporting settings and lost secrets.
class ImportSummary extends MapView<String, int> {
  ImportSummary(super.map, {
    this.report = const RestoreReport(),
    this.keysWritten = const {},
    this.needsReentry = const [],
    this.unreadableSecrets = const [],
    this.refusedPrefs = const [],
  });

  final RestoreReport report;
  final Set<String> keysWritten;
  final List<String> needsReentry;
  /// Read failed or timed out; absence is unknown. A later import retries it.
  final List<String> unreadableSecrets;
  /// Settings skipped because they were unreadable or their selection was withheld.
  final List<String> refusedPrefs;
}

/// What a restore had committed when it stopped. Pass one to
/// [LocalDb.importFromDbFile] and read it in the catch: the thrown error is
/// unchanged, this only says how far the merge got. Rows are for tables that
/// finished; [days] counts days of a committed day_result page.
class RestoreProgress {
  final _restored = <String, int>{};
  int? snapshotMs;
  int unreadableRows = 0;
  final _sounds = <String, SoundStatus>{};
  final _missing = <String>[];

  // A non-null marker still establishes the install. Only a failed publication
  // may add an exception for a selection that already exists on this phone.
  String? previousSettingsMarker;
  final _retrySounds = <String>[];
  String get settingsMarker => ['1', ..._retrySounds].join(':');

  bool? _filesOmitted;
  bool markersComplete = false;
  int? _latestDeleteMs;
  int _erasedAgain = 0;
  bool _hasUnreadableMarkers = false;

  void recordDeletions(int latest, int affected, int bad,
      {bool countUnreadable = true}) {
    if (latest > (_latestDeleteMs ?? 0)) _latestDeleteMs = latest;
    _erasedAgain = affected;
    if (bad > 0) _hasUnreadableMarkers = true;
    if (countUnreadable) unreadableRows += bad;
  }

  // Called after the page transaction or settings write has returned.
  void recordRestored(String feature, int changed) {
    if (changed > 0) _restored[feature] = (_restored[feature] ?? 0) + changed;
  }

  RestoreReport get report => RestoreReport(
    restored: Map.unmodifiable(_restored),
    snapshotMs: snapshotMs,
    latestDeleteMs: _latestDeleteMs,
    markersComplete: markersComplete,
    hasUnreadableMarkers: _hasUnreadableMarkers,
    erasedAgain: _erasedAgain,
    unreadable: unreadableRows + refusedPrefs.length,
    sounds: Map.unmodifiable(_sounds),
    missingFiles: List.unmodifiable(_missing),
    filesOmitted: _filesOmitted,
  );

  /// Table (or step) being worked on, so it names where a failure happened.
  String phase = 'opening backup';
  final Map<String, int> counts = {};
  int days = 0;
  /// Settings written / refused so far, kept if the settings step throws.
  final keysWritten = <String>{};
  final refusedPrefs = <String>[];
  /// True once any page committed, i.e. a retry has rows to skip over.
  bool committed = false;
  /// Settings restored after a merge that threw, for the partial report.
  ImportSummary? settings;
  /// Set when that settings restore itself threw; the cursor stays unset.
  String? settingsError;
  int Function()? daysProbe;
  int get rows => counts.entries
      .where((e) => !e.key.startsWith('_'))
      .fold(0, (a, e) => a + e.value);
}

bool _backedUp(String key) => !kPrefsNotBackedUp.containsKey(key) &&
    (declaredSettings[key]?.field.kind.travels ?? true);

(String, String)? _encode(Object? value) => switch (value) {
  bool b => ('bool', '$b'),
  int i => ('int', '$i'),
  double d => ('double', '$d'),
  String s => ('string', s),
  List l => ('stringList', jsonEncode(l.cast<String>())),
  _ => null,
};

/// The profile with its declared reproductive state taken out. The cycle
/// screen promises that answer never leaves the phone, and every export —
/// full, settings-only, CSV — reads its settings from here. A profile that
/// will not parse goes as it is: it cannot be checked, and dropping the whole
/// profile would lose every other setting in it.
Object? _withoutReproState(Object? raw) {
  if (raw is! String) return raw;
  try {
    final m = jsonDecode(raw);
    if (m is! Map || !m.containsKey('repro_state')) return raw;
    return jsonEncode(Map.of(m)..remove('repro_state'));
  } catch (_) {
    return raw;
  }
}

Future<int> _selectedSoundBytes(SoundFiles sounds) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  var bytes = 0;
  final seen = <String>{};
  for (final key in sounds._fields.keys) {
    final name = sounds._name(key, prefs.get(key));
    if (name != null && seen.add(name)) bytes += await sounds._length(name) ?? 0;
  }
  return bytes;
}

Future<void> writeBackupPrefs(String path, {int? snapshotMs,
    SoundFiles? sounds, bool includeSounds = true}) async {
  final stamp = snapshotMs ?? DateTime.now().millisecondsSinceEpoch;
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  final copy = await openDatabase(path, singleInstance: false);
  try {
    await copy.scopedTransaction((tx) async {
      if (sounds == null) {
        await tx.execute('CREATE TABLE backup_snapshot (at_ms INTEGER NOT NULL)');
      } else {
        // Omission is a decision about the whole copy, even when there are
        // no references or every selection loses to a newer local choice.
        await tx.execute('CREATE TABLE backup_snapshot (at_ms INTEGER NOT NULL, '
            'sounds_omitted INTEGER NOT NULL)');
      }
      await tx.insert('backup_snapshot', {
        'at_ms': stamp,
        if (sounds != null) 'sounds_omitted': includeSounds ? 0 : 1,
      });
      await tx.execute('CREATE TABLE backup_prefs '
          '(key TEXT PRIMARY KEY, type TEXT NOT NULL, value TEXT NOT NULL)');
      final names = <String>{};
      for (final key in prefs.getKeys()) {
        if (!_backedUp(key)) continue;
        final raw = prefs.get(key);
        if (sounds != null && sounds._fields.containsKey(key)) {
          final name = sounds._name(key, raw);
          if (name == null) {
            // Count a selection we cannot carry without copying a possible
            // path into the preferences or ever opening it as a file.
            if (raw is String && raw.isNotEmpty) names.add(_unavailableId(key));
            continue;
          }
          names.add(name);
        }
        final value = _encode(
            key == 'local_profile_json' ? _withoutReproState(raw) : raw);
        if (value == null) continue;
        await tx.insert('backup_prefs', {
          'key': key, 'type': value.$1, 'value': value.$2,
        });
      }
      try {
        await sounds?._export(tx, names, includeSounds);
      } on DatabaseException catch (error) {
        // Platform errors can include bound filenames and BLOBs.
        if (((error.getResultCode() ?? 0) & 0xff) == 13) {
          throw StateError('Could not write sound files because the disk is full');
        }
        throw StateError('Could not write sound files to the backup');
      }
      // Presence only, never the credential or its denylisted preference.
      // Do not access the keychain during export (it may be locked).
      await tx.execute('CREATE TABLE backup_secrets (key TEXT PRIMARY KEY)');
      if (prefs.get('coach_api_key_present') == true) {
        await tx.insert('backup_secrets', {'key': 'coach_api_key'});
      }
      if (prefs.get('coach_chatgpt_present') == true) {
        await tx.insert('backup_secrets', {'key': 'coach_chatgpt'});
      }
      final server = prefs.get('coach_base_url');
      if (server is String && server.isNotEmpty && server != kDefaultCoachBaseUrl) {
        await tx.insert('backup_secrets', {'key': 'coach_base_url'});
      }
    });
  } finally {
    await copy.close();
  }
}

Future<bool> _hasTable(Database db, String table) async =>
    (await db.rawQuery('SELECT 1 FROM sqlite_master '
        "WHERE type = 'table' AND name = ?", [table])).isNotEmpty;

Future<bool> _write(SharedPreferences prefs, String key,
    String type, String value) async {
  switch (type) {
    case 'bool':
      if (value != 'true' && value != 'false') {
        throw const FormatException('invalid preference boolean');
      }
      return prefs.setBool(key, value == 'true');
    case 'int':
      return prefs.setInt(key, int.parse(value));
    case 'double':
      final d = double.parse(value);
      if (!d.isFinite) throw const FormatException('invalid preference number');
      return prefs.setDouble(key, d);
    case 'string':
      return prefs.setString(key, value);
    case 'stringList':
      final list = jsonDecode(value);
      if (list is! List || list.any((v) => v is! String)) {
        throw const FormatException('invalid preference list');
      }
      return prefs.setStringList(key, list.cast<String>());
    default:
      throw FormatException('unknown preference type $type');
  }
}

/// This phone has no server of its own: unset, blank, or the default saved
/// explicitly. Either way the user would silently stay on the default.
bool _needsServerReentry(String? saved) {
  final v = saved?.trim() ?? '';
  return v.isEmpty || v == kDefaultCoachBaseUrl;
}

Future<ImportSummary> restoreBackupPrefs(String path, Map<String, int> counts, {
  required bool freshInstall,
  SoundFiles? sounds,
  bool dropHealthExports = false,
  Future<bool> Function(String, Object?)? acceptSelection,
  RestoreProgress? progress,
}) async {
  if (sounds != null) {
    return withStorageOperation(() => _restorePrefs(path, counts, freshInstall,
        dropHealthExports, acceptSelection, progress, sounds));
  }
  return _restorePrefs(path, counts, freshInstall, dropHealthExports,
      acceptSelection, progress, sounds);
}

Future<ImportSummary> _restorePrefs(String path, Map<String, int> counts,
    bool freshInstall, bool dropHealthExports,
    Future<bool> Function(String, Object?)? acceptSelection,
    RestoreProgress? progress, SoundFiles? sounds) async {
  final src = await openDatabase(path, readOnly: true, singleInstance: false);
  try {
    final receipt = progress ?? RestoreProgress();
    final written = receipt.keysWritten;
    final refused = receipt.refusedPrefs;
    if (await _hasTable(src, 'backup_snapshot')) {
      final rows = await src.query('backup_snapshot', limit: 2);
      final stamp = rows.length == 1 ? rows.single['at_ms'] : null;
      if (sounds != null && rows.length == 1) {
        receipt._filesOmitted = switch (rows.single['sounds_omitted']) {
          int value when value == 0 || value == 1 => value == 1,
          _ => null,
        };
      }
      if (stamp is int && stamp > 0 && stamp <= DateTime.now().millisecondsSinceEpoch) {
        receipt.snapshotMs = stamp;
      }
    }
    if (await _hasTable(src, 'backup_prefs')) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final legacyPct = prefs.get('notif_battery_pct');
      final hadLegacyBatteryPct =
          legacyPct != null && legacyPct != defaultBatteryAlertPercent;
      final rows = await src.query('backup_prefs');
      final files = sounds == null ? null : _SoundRestore(sounds, src, receipt);
      if (files != null) {
        await files.inspect(rows, (key) async {
          if (!freshInstall && prefs.containsKey(key)) return false;
          return acceptSelection == null || await acceptSelection(key, null);
        });
      }
      for (final row in rows) {
        // A non-text key means an incompatible settings table. Preserve
        // the failure so a retry still gets the fresh-install verdict.
        final key = row['key'] as String;
        if (!_backedUp(key)) continue;
        final file = sounds?._fields.containsKey(key) ?? false;
        final local = file ? prefs.get(key) : null;
        Map<String, Object?>? retry;
        if (!freshInstall && prefs.containsKey(key)) {
          if (!file) continue;
          retry = await files!.retryMetadata(key, row['value'], local);
          if (retry == null) continue;
        }
        // The low-battery levels replaced a single threshold. On an install
        // that still holds only the old key, that IS this phone's choice
        // (NotificationPrefs.resolveBatteryLevels reads it), so a backup's
        // levels must not override it, the same way the old key would have
        // been kept.
        if (!freshInstall &&
            key == 'notif_battery_levels' &&
            hadLegacyBatteryPct) {
          continue;
        }
        // What was sent to ONE phone's health store is not portable: carried
        // over, it keeps these weighings from ever reaching this phone's.
        if (dropHealthExports && key.startsWith('health_weight_')) continue;
        // A malformed row is skipped and reported, so one bad value cannot
        // block every setting after it. Storage refusing a write is a real
        // failure and must not be reported as a successful restore.
        if (acceptSelection != null && !await acceptSelection(key, row['value'])) {
          refused.add(key);
          continue;
        }
        final want = file ? 'string' : expectedPrefType(key);
        if (want != null && row['type'] != want) {
          refused.add(key);
          continue;
        }
        final bool ok;
        try {
          final declared = declaredSettings[key];
          if (declared != null && (row['value'] is! String ||
              declared.field.decode(row['value'] as String) == null)) {
            refused.add(key);
            continue;
          }
          if (file) {
            final selection = await files!.resolve(key, row['value'], local, retry);
            if (selection == null) continue;
            // A name alone cannot prove identity across two phones.
            if (receipt._sounds[key] != SoundStatus.included &&
                prefs.containsKey(key)) {
              continue;
            }
            // SharedPreferences updates its cache before the platform returns.
            // On refusal restore the old choice in memory as well as on disk.
            try {
              ok = await _write(prefs, key, 'string', selection);
            } catch (_) {
              await prefs.reload();
              rethrow;
            }
            if (!ok) await prefs.reload();
          } else {
            ok = await _write(prefs, key, '${row['type']}', '${row['value']}');
          }
        } on FormatException {
          refused.add(key);
          continue;
        }
        if (!ok) throw StateError('Could not restore preference $key');
        written.add(key);
        receipt.recordRestored(declaredSettings[key]?.feature ?? 'settings', 1);
        if (file) sounds!.debugAfterWrite?.call('preference');
      }
    }
    final needs = <String>[];
    final unreadable = <String>[];
    if (await _hasTable(src, 'backup_secrets') &&
        (await src.query('backup_secrets', where: 'key = ?',
            whereArgs: ['coach_api_key'])).isNotEmpty) {
      try {
        final key = await const FlutterSecureStorage().read(key: 'coach_api_key')
            .timeout(const Duration(seconds: 6));
        if (key == null || key.isEmpty) needs.add('coach_api_key');
      } catch (_) {
        unreadable.add('coach_api_key');
      }
    }
    if (await _hasTable(src, 'backup_secrets') &&
        (await src.query('backup_secrets', where: 'key = ?',
            whereArgs: ['coach_base_url'])).isNotEmpty &&
        _needsServerReentry((await SharedPreferences.getInstance())
            .getString('coach_base_url'))) {
      needs.add('coach_base_url');
    }
    if (await _hasTable(src, 'backup_secrets') &&
        (await src.query('backup_secrets', where: 'key = ?',
            whereArgs: ['coach_chatgpt'])).isNotEmpty &&
        (await SharedPreferences.getInstance()).get('coach_chatgpt_present') != true) {
      needs.add('coach_chatgpt');
    }
    return ImportSummary(counts, report: receipt.report,
        keysWritten: Set.unmodifiable(written), needsReentry: List.unmodifiable(needs),
        unreadableSecrets: List.unmodifiable(unreadable),
        refusedPrefs: List.unmodifiable(refused));
  } finally {
    await src.close();
  }
}
