import 'dart:isolate';
import 'dart:math';

import 'package:path/path.dart' as p;

import 'disk.dart';
import 'level_library.dart';
import 'library_organizer.dart';

/// What a file in the library is, by its extension.
enum FileKind {
  image({'.png', '.jpg', '.jpeg', '.gif', '.bmp', '.webp', '.psd', '.pdn', '.tga', '.tif', '.tiff'}),
  video({'.mp4', '.webm', '.mov', '.avi', '.mkv', '.m4v', '.wmv', '.mpg', '.mpeg', '.ogv'}),
  audio({'.ogg', '.mp3', '.wav', '.flac', '.m4a', '.aac', '.aif', '.aiff', '.wma'}),
  chart({'.adofai'}),
  other({});

  const FileKind(this.extensions);

  final Set<String> extensions;

  static final _byExtension = {
    for (final kind in values)
      for (final extension in kind.extensions) extension: kind,
  };

  static FileKind of(String fileName) => _byExtension[p.extension(fileName).toLowerCase()] ?? other;
}

/// A level in the library (a [LevelEntry] or [ExternalLevelEntry]) and what it takes on disk now.
class StoredLevel {
  const StoredLevel({required this.entry, required this.bytes});

  final LibraryEntry entry;
  final int bytes;
}

/// What the library folder takes on disk.
class LibraryStorage {
  const LibraryStorage({required this.levels, required this.kinds, required this.leftovers, this.drive});

  /// Every level, wherever it is in the library.
  final List<StoredLevel> levels;

  /// Bytes per kind of file, over the whole library folder.
  final Map<FileKind, int> kinds;

  /// Bytes left in the temporary folder by downloads that were cut off (or that are running now).
  final int leftovers;

  /// The drive the library is on, or null if unknown.
  final ({int size, int free})? drive;

  /// Bytes on that drive that don't belong to the library, or null if unknown.
  int? get outside => switch (drive) {
    (:final size, :final free) => max(0, size - free - total),
    null => null,
  };

  int get total => kinds.values.fold(0, (sum, bytes) => sum + bytes);

  /// Measures the library on disk, in the background. The sizes in the index are the ones at download time, and levels
  /// added by hand aren't in it.
  static Future<LibraryStorage> measure(LevelLibrary library) {
    final root = library.rootPath;
    final installed = library.getAll();
    return Isolate.run(() => scan(root, installed));
  }

  static LibraryStorage scan(String root, List<InstalledLevel> installed) {
    // Windows ignores case in paths, so a folder renamed in Explorer may differ from the index.
    final byPath = {for (final level in installed) _normalize(level.folderName).toLowerCase(): level};
    final entries = <LibraryEntry>[];
    final sizes = <int>[];
    final kinds = {for (final kind in FileKind.values) kind: 0};
    var leftovers = 0;

    // Levels with another downloaded level inside. They aren't listed, since deleting them would delete that one too.
    final containers = <int>{};

    // Folders to look into, with the level they belong to (an index in [entries]).
    final waiting = <(String path, int? level)>[('', null)];
    while (waiting.isNotEmpty) {
      final (path, outer) = waiting.removeLast();
      final children = Disk.list(p.join(root, path));
      final temporary = path.split('/').first == LevelLibrary.tempFolderName;
      // Folders the library page doesn't show either.
      final hidden = path.split('/').any((name) => name.startsWith('.'));

      var level = outer;
      final known = byPath[path.toLowerCase()];
      if (known != null) {
        if (outer != null) containers.add(outer);
        level = entries.length;
        entries.add(LevelEntry(name: p.posix.basename(path), relativePath: path, level: known));
        sizes.add(0);
      } else if (outer == null && path.isNotEmpty && !hidden && children.any(_isChart)) {
        level = entries.length;
        entries.add(ExternalLevelEntry(name: p.posix.basename(path), relativePath: path));
        sizes.add(0);
      }

      for (final child in children) {
        if (child.isFolder) {
          waiting.add((path.isEmpty ? child.name : '$path/${child.name}', level));
          continue;
        }
        final kind = temporary ? FileKind.other : FileKind.of(child.name);
        kinds[kind] = kinds[kind]! + child.size;
        if (temporary) leftovers += child.size;
        if (level != null) sizes[level] += child.size;
      }
    }

    return LibraryStorage(
      levels: [
        for (final (index, entry) in entries.indexed)
          if (!containers.contains(index)) StoredLevel(entry: entry, bytes: sizes[index]),
      ],
      kinds: kinds,
      leftovers: leftovers,
      drive: Disk.driveOf(root),
    );
  }

  static bool _isChart(DiskEntry entry) => !entry.isFolder && FileKind.of(entry.name) == FileKind.chart;

  static String _normalize(String path) => path.replaceAll(r'\', '/').replaceAll(RegExp(r'^/+|/+$'), '');
}
