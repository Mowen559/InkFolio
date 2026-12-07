import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'filesystem_path_resolver.dart';

/// 每个规则引擎独立持有的有界二进制文件句柄。
class RandomAccessFileBridge {
  RandomAccessFileBridge(this.ruleFilesDirectory);
  final String? ruleFilesDirectory;
  final _files = <int, ({RandomAccessFile file, bool writable})>{};
  int _next = 0;
  static const maxFileSize = 64 * 1024 * 1024;
  static const maxBlockSize = 64 * 1024;

  String invoke(dynamic raw) {
    try {
      final args = raw is Map
          ? Map<String, dynamic>.from(raw)
          : jsonDecode(raw.toString()) as Map<String, dynamic>;
      return jsonEncode({'ok': true, 'value': _execute(args)});
    } catch (error) {
      return jsonEncode({'ok': false, 'error': error.toString()});
    }
  }

  int _integer(dynamic value, int limit) {
    if (value is! int || value < 0 || value > limit) {
      throw RangeError('RandomAccessFile bounds');
    }
    return value;
  }

  File _resolve(String raw) {
    final root = ruleFilesDirectory?.trim();
    final rootPath = p.normalize(p.absolute(root != null && root.isNotEmpty
        ? root
        : FilesystemPathResolver.persistentRootDirectory ??
            FilesystemPathResolver.legacyTempRootDirectory));
    var clean =
        FilesystemPathResolver.sanitizeInputPath(raw).replaceAll('\\', '/');
    if (clean.split('/').contains('..')) {
      throw const FileSystemException('File path denied');
    }
    if (clean.startsWith('hiker://files/')) {
      clean = clean.substring('hiker://files/'.length);
    }
    if (clean.startsWith('file://')) clean = Uri.parse(clean).toFilePath();
    final targetPath =
        p.normalize(p.isAbsolute(clean) ? clean : p.join(rootPath, clean));
    if (!p.isWithin(rootPath, targetPath)) {
      throw const FileSystemException('File path denied');
    }
    Directory(rootPath).createSync(recursive: true);
    var ancestor = targetPath;
    while (FileSystemEntity.typeSync(ancestor, followLinks: false) ==
        FileSystemEntityType.notFound) {
      ancestor = p.dirname(ancestor);
    }
    final realRoot = Directory(rootPath).resolveSymbolicLinksSync();
    final realAncestor = File(ancestor).resolveSymbolicLinksSync();
    if (realAncestor != realRoot && !p.isWithin(realRoot, realAncestor)) {
      throw const FileSystemException('File link escapes sandbox');
    }
    return File(targetPath);
  }

  int _open(Map<String, dynamic> args) {
    if (_files.length >= 32) throw StateError('RandomAccessFile handle limit');
    final mode = args['mode'];
    if (!['r', 'rw', 'rws', 'rwd'].contains(mode)) {
      throw ArgumentError('Invalid file mode');
    }
    final target = _resolve(args['path'].toString());
    if (target.existsSync() && target.lengthSync() > maxFileSize) {
      throw RangeError('RandomAccessFile size limit');
    }
    final writable = mode != 'r';
    if (writable) target.parent.createSync(recursive: true);
    final file =
        target.openSync(mode: writable ? FileMode.append : FileMode.read);
    final handle = ++_next;
    _files[handle] = (file: file, writable: writable);
    return handle;
  }

  Object? _execute(Map<String, dynamic> args) {
    final op = args['op'];
    if (op == 'open') return _open(args);
    final entry = _files[args['handle']];
    if (entry == null) throw StateError('RandomAccessFile is closed');
    final file = entry.file;
    switch (op) {
      case 'length':
        return file.lengthSync();
      case 'close':
        file.closeSync();
        _files.remove(args['handle']);
        return true;
      case 'truncate':
        if (!entry.writable) throw StateError('RandomAccessFile is read-only');
        file.truncateSync(_integer(args['size'], maxFileSize));
        return true;
      case 'read':
        file.setPositionSync(_integer(args['position'], maxFileSize));
        return file.readSync(_integer(args['length'], maxBlockSize)).toList();
      case 'write':
        if (!entry.writable) throw StateError('RandomAccessFile is read-only');
        final bytes = args['bytes'] as List;
        _integer(bytes.length, maxBlockSize);
        final position = _integer(args['position'], maxFileSize);
        _integer(position + bytes.length, maxFileSize);
        final data = bytes.map((value) => _integer(value, 255)).toList();
        file.setPositionSync(position);
        file.writeFromSync(data);
        return data.length;
      default:
        throw ArgumentError('Unknown random file operation: $op');
    }
  }

  void close() {
    for (final entry in _files.values) {
      try {
        entry.file.closeSync();
      } catch (_) {}
    }
    _files.clear();
  }
}
