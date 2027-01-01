import 'settings.dart' show StoredKind;

/// A folder is identified by its creator and path pattern. The trailing star
/// marks a unique suffix supplied by Directory.createTemp.
final class StoredFolder {
  const StoredFolder(this.creator, this.path, this.kind, this.contents);
  final String creator;
  final String path;
  final StoredKind kind;
  final String contents;

  // Only direct children of a private root can be swept. Nested folders
  // follow their parent. Voice and automatic backup have their own owners.
  bool matchesReset(String name, {required bool system}) {
    if (kind != StoredKind.running && kind != StoredKind.rebuilt) return false;
    final slash = path.lastIndexOf('/');
    if (slash < 0) return false;
    final root = path.substring(0, slash);
    if (system ? root != 'Directory.systemTemp' : !_cacheRoots.contains(root)) {
      return false;
    }
    final leaf = path.substring(slash + 1);
    if (!leaf.endsWith('*')) return name == leaf;
    final prefix = leaf.substring(0, leaf.length - 1);
    return name.startsWith(prefix) && _tempSuffix.hasMatch(name.substring(prefix.length));
  }
}

const _cacheRoots = {
  'root.path', 'tmp.path', '(await getTemporaryDirectory())',
};
final _tempSuffix = RegExp(r'^[a-zA-Z0-9]{6}$');

const _temp = StoredKind.running;
const storedFolders = [
  StoredFolder(
    'ui2/exercise3d/clip_store.dart',
    r"${_dir!.path}/${path.split('/').first}",
    StoredKind.rebuilt,
    'Versioned exercise clips and drawing assets',
  ),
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
  ),
  StoredFolder(
    'data/csv_export.dart',
    'root.path/openstrap_csv',
    _temp,
    'CSV shares',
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
  ),
  StoredFolder(
    'data/export_retention.dart',
    'tmp.path/db_share',
    _temp,
    'Manual exports',
  ),
  // Outside the cache, so the OS cannot empty it. Reset deletes it first, by
  // dropHeldNoopImports.
  StoredFolder(
    'import/held_noop_import.dart',
    'support.path/held_imports',
    _temp,
    'NOOP imports waiting for a profile',
  ),
  StoredFolder(
    'import/import_container.dart',
    'tmp.path/file_picker',
    _temp,
    'Private copies of picked files',
  ),
  StoredFolder(
    'import/import_container.dart',
    'Directory.systemTemp/openstrap_gz_*',
    _temp,
    'Inflated files',
  ),
  StoredFolder(
    'import/import_container.dart',
    'Directory.systemTemp/openstrap_noopbak_*',
    _temp,
    'Unpacked backup',
  ),
  StoredFolder(
    'import/import_container.dart',
    'Directory.systemTemp/openstrap_import_*',
    _temp,
    'Picked archives',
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
  ),
  // The share_plus plugin makes this folder on Android, for every share. It
  // empties it only when the next share starts.
  StoredFolder(
    'ui2/profile/data.dart',
    'tmp.path/share_plus',
    _temp,
    'Copies handed to the share sheet',
  ),
  StoredFolder(
    'ui2/activity/share.dart',
    '(await getTemporaryDirectory())/share_image_*',
    _temp,
    'Shared card images',
  ),
  StoredFolder(
    'ui2/activity/tiles.dart',
    'tmp.path/osm_tiles',
    StoredKind.rebuilt,
    'Map tiles',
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
