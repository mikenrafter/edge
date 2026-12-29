part of 'backup_extras.dart';

enum SoundStatus { included, omitted, unavailable, corrupt, legacy }

/// An owner supplies its private directory and its D6 file selections.
final class SoundFiles {
  SoundFiles(this.directory, this.settings);

  final Directory directory;
  final List<StoredSetting<String>> settings;
  void Function(String step)? debugAfterWrite;

  Future<int> selectedBytes() async => 0;
}
