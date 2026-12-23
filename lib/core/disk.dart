import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

/// A file or folder with the size of the file (0 for folders).
typedef DiskEntry = ({String name, int size, bool isFolder});

typedef _FindFirst = int Function(Pointer<Utf16>, int, Pointer<Uint8>, int, Pointer<Void>, int);
typedef _FindFirstNative = IntPtr Function(Pointer<Utf16>, Int32, Pointer<Uint8>, Int32, Pointer<Void>, Uint32);

/// Reading sizes from the disk.
///
/// dart:io asks for the size of every file separately. Windows already returns it while listing a folder, which is ten
/// times faster in a library with tens of thousands of files.
abstract final class Disk {
  static final _kernel32 = DynamicLibrary.open('kernel32.dll');
  static final _findFirst = _kernel32.lookupFunction<_FindFirstNative, _FindFirst>('FindFirstFileExW');
  static final _findNext = _kernel32
      .lookupFunction<Int32 Function(IntPtr, Pointer<Uint8>), int Function(int, Pointer<Uint8>)>('FindNextFileW');
  static final _findClose = _kernel32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('FindClose');
  static final _freeSpace = _kernel32
      .lookupFunction<
        Int32 Function(Pointer<Utf16>, Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>),
        int Function(Pointer<Utf16>, Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>)
      >('GetDiskFreeSpaceExW');

  /// What is directly inside [folder] (an absolute path), without links to other folders.
  /// Empty when it doesn't exist or can't be read.
  static List<DiskEntry> list(String folder) => Platform.isWindows ? _listWindows(folder) : _listPortable(folder);

  // Layout of WIN32_FIND_DATAW.
  static const _dataSize = 592;
  static const _sizeHigh = 28;
  static const _sizeLow = 32;
  static const _linkKind = 36;
  static const _name = 44;

  static const _isFolder = 0x10;
  static const _isReparsePoint = 0x400;

  /// Junctions and symbolic links. Other reparse points (OneDrive) are ordinary folders.
  static const _links = [0xA0000003, 0xA000000C];

  static List<DiskEntry> _listWindows(String folder) {
    final result = <DiskEntry>[];
    final pattern = _longPath(p.windows.join(folder, '*')).toNativeUtf16();
    final data = calloc<Uint8>(_dataSize);
    try {
      // FindExInfoBasic (no 8.3 names), FindExSearchNameMatch, FIND_FIRST_EX_LARGE_FETCH.
      final search = _findFirst(pattern, 1, data, 0, nullptr, 2);
      if (search == -1) return result;
      do {
        final name = (data + _name).cast<Utf16>().toDartString();
        if (name == '.' || name == '..') continue;
        final attributes = data.cast<Uint32>().value;
        final isFolder = attributes & _isFolder != 0;
        if (attributes & _isReparsePoint != 0 && _links.contains((data + _linkKind).cast<Uint32>().value)) continue;
        final size = ((data + _sizeHigh).cast<Uint32>().value << 32) + (data + _sizeLow).cast<Uint32>().value;
        result.add((name: name, size: isFolder ? 0 : size, isFolder: isFolder));
      } while (_findNext(search, data) != 0);
      _findClose(search);
      return result;
    } finally {
      calloc.free(data);
      malloc.free(pattern);
    }
  }

  /// The form that Windows accepts beyond 260 characters.
  static String _longPath(String path) {
    final absolute = p.windows.normalize(path);
    if (absolute.startsWith(r'\\?\')) return absolute;
    return absolute.startsWith(r'\\') ? r'\\?\UNC' + absolute.substring(1) : r'\\?\' + absolute;
  }

  static List<DiskEntry> _listPortable(String folder) {
    try {
      return [
        for (final entity in Directory(folder).listSync(followLinks: false))
          if (entity is File)
            (name: p.basename(entity.path), size: entity.statSync().size, isFolder: false)
          else if (entity is Directory)
            (name: p.basename(entity.path), size: 0, isFolder: true),
      ];
    } on FileSystemException {
      return const [];
    }
  }

  /// [sizeOf] all of [folders] together, in the background.
  static Future<int> measure(List<String> folders) =>
      Isolate.run(() => folders.fold<int>(0, (sum, folder) => sum + sizeOf(folder)));

  /// Total size of the files anywhere inside [folder].
  static int sizeOf(String folder) {
    var total = 0;
    final waiting = [folder];
    while (waiting.isNotEmpty) {
      final current = waiting.removeLast();
      for (final entry in list(current)) {
        total += entry.size;
        if (entry.isFolder) waiting.add(p.join(current, entry.name));
      }
    }
    return total;
  }

  /// Size and free space of the drive that [folder] is on, or null if unknown.
  static ({int size, int free})? driveOf(String folder) {
    if (!Platform.isWindows) return null;
    final path = folder.toNativeUtf16();
    final bytes = calloc<Uint64>(2);
    try {
      return _freeSpace(path, bytes, bytes + 1, nullptr) == 0 ? null : (size: bytes[1], free: bytes[0]);
    } finally {
      calloc.free(bytes);
      malloc.free(path);
    }
  }
}
