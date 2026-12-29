import 'settings.dart' show StoredKind;

/// A folder is identified by its creator and path pattern. The trailing star
/// marks a unique suffix supplied by Directory.createTemp.
final class StoredFolder {
  const StoredFolder(this.creator, this.path, this.kind, this.contents,
      {this.cache = false, this.scratch = false});

  // Only direct children of a private root can be swept. Nested folders
  // follow their parent. Voice and automatic backup have their own owners.
  final bool cache;
  final bool scratch;

  bool matchesReset(String name, {required bool system, required bool sharesOnly}) {
    if (!(system ? scratch : cache)) return false;
    if (sharesOnly && kind != StoredKind.running) return false;
    final leaf = path.split('/').last;
    if (!leaf.endsWith('*')) return name == leaf;
    final prefix = leaf.substring(0, leaf.length - 1);
    return name.startsWith(prefix) && _tempSuffix.hasMatch(name.substring(prefix.length));
  }

  final String creator;
  final String path;
  final StoredKind kind;
  final String contents;
}

final _tempSuffix = RegExp(r'^[a-zA-Z0-9]{6}$');
const _temp = StoredKind.running;
const storedFolders = [
  StoredFolder(
    'data/auto_backup.dart',
    r'root.path/OpenStrap Backups',
    StoredKind.record,
    'Scheduled backups',
  ),
  StoredFolder(
    'data/backup_storage.dart',
    '(await getTemporaryDirectory())/backup_*',
    _temp,
    'Backup staging',
    cache: true,
  ),
  StoredFolder(
    'data/csv_export.dart',
    'root.path/openstrap_csv',
    _temp,
    'CSV shares',
    cache: true,
  ),
  StoredFolder(
    'data/csv_export.dart',
    r'parent.path/$stamp',
    _temp,
    'One CSV export',
  ),
  StoredFolder(
    'data/db_restore_open.dart',
    'Directory.systemTemp/openstrap_restore_*',
    _temp,
    'Restore staging',
    scratch: true,
  ),
  StoredFolder(
    'data/export_retention.dart',
    'tmp.path/db_share',
    _temp,
    'Manual exports',
    cache: true,
  ),
  StoredFolder(
    'import/import_container.dart',
    'Directory.systemTemp/openstrap_gz_*',
    _temp,
    'Inflated files',
    scratch: true,
  ),
  StoredFolder(
    'import/import_container.dart',
    'Directory.systemTemp/openstrap_noopbak_*',
    _temp,
    'Unpacked backup',
    scratch: true,
  ),
  StoredFolder(
    'import/import_container.dart',
    'Directory.systemTemp/openstrap_import_*',
    _temp,
    'Picked archives',
    scratch: true,
  ),
  StoredFolder(
    'import/import_container.dart',
    r'tempDir.path/a${archiveIndex++}',
    _temp,
    'One archive',
  ),
  StoredFolder(
    'import/noop_backup_import.dart',
    'Directory.systemTemp/openstrap_noopfix_*',
    _temp,
    'Backup repair',
    scratch: true,
  ),
  StoredFolder(
    'import/own_export_import.dart',
    'scratch/own_zip_*',
    _temp,
    'Unpacked export',
  ),
  StoredFolder(
    'import/own_export_import.dart',
    'scratch/settings_csv_*',
    _temp,
    'Imported settings',
  ),
  StoredFolder(
    'ui2/onboarding/welcome.dart',
    'Directory.systemTemp/openstrap_import_*',
    _temp,
    'Onboarding import',
    scratch: true,
  ),
  StoredFolder(
    'ui2/activity/tiles.dart',
    r'${(await getTemporaryDirectory()).path}/osm_tiles',
    StoredKind.rebuilt,
    'Map tiles',
    cache: true,
  ),
  StoredFolder(
    'voice/voice_store.dart',
    r'$base/voices',
    StoredKind.rebuilt,
    'Downloaded voice packs',
  ),
  StoredFolder(
    'voice/voice_store.dart',
    r'${root.path}/.tmp-${p.id}',
    _temp,
    'Voice download',
  ),
  StoredFolder(
    'voice/voice_store.dart',
    r'${tmp.path}/out',
    _temp,
    'Unpacked voice pack',
  ),
];
