import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import '../engine/bridge/engine_filesystem_bridge.dart';
import 'toolkit_models.dart';
import 'tvbox_live_parser.dart';

typedef RemoteBytesFetcher = Future<List<int>?> Function(Uri uri);

/// CatVod / 猫源本地目录、ZIP 包与远程订阅（.md5/.gz/.js/.zip）识别及沙箱导入器
class CatVodPackageImporter {
  CatVodPackageImporter._();

  static bool looksLikeCatVodIndex(String jsText) =>
      jsText.contains('catServerFactory') ||
      RegExp(r'\bexport\b.*\bfunction\s+start\b|exports\.start\s*=|start\s*\(').hasMatch(jsText);

  /// 探测 ZIP 归档是否为 CatVod 包（根级或单子目录内含 index.js），命中则整体解包注册
  static Future<ToolkitResourceEntry?> tryImportZip(
    String zipPath,
    Archive archive, {
    String? sandboxBaseOverride,
  }) async {
    final indexEntries = archive.files
        .where((f) => f.isFile && p.basename(f.name).toLowerCase() == 'index.js')
        .toList();
    if (indexEntries.isEmpty) return null;

    ArchiveFile? matchedIndex;
    for (final f in indexEntries) {
      final text = utf8.decode(f.content as List<int>, allowMalformed: true);
      if (looksLikeCatVodIndex(text)) {
        matchedIndex = f;
        break;
      }
    }
    if (matchedIndex == null) return null;

    final slug = _safeSlug(p.basenameWithoutExtension(zipPath));
    final rootDir = await _resolveTargetDir(slug, sandboxBaseOverride: sandboxBaseOverride);
    final prefix = p.dirname(matchedIndex.name.replaceAll('\\', '/'));
    final cleanPrefix = (prefix == '.' || prefix.isEmpty) ? '' : '$prefix/';

    for (final f in archive.files) {
      if (!f.isFile) continue;
      final norm = f.name.replaceAll('\\', '/');
      if (norm.contains('..')) continue;
      final rel = cleanPrefix.isNotEmpty && norm.startsWith(cleanPrefix) ? norm.substring(cleanPrefix.length) : norm;
      final outFile = File(p.join(rootDir.path, rel.replaceAll('/', Platform.pathSeparator)));
      await outFile.parent.create(recursive: true);
      await outFile.writeAsBytes(f.content as List<int>, flush: true);
    }

    return ToolkitResourceEntry(
      id: TvBoxLiveParser.stableId('tvbox_cat', rootDir.path),
      kind: 'tvbox_cat',
      title: p.basenameWithoutExtension(zipPath),
      baseUrl: rootDir.path,
      group: 'CatVod 猫源',
    );
  }

  /// 检测目录本身是否为 CatVod 猫源目录，并镜像至持久化沙箱
  static Future<ToolkitResourceEntry?> tryImportDirectory(
    String sourceDirPath, {
    String? sandboxBaseOverride,
  }) async {
    final idxFile = File(p.join(sourceDirPath, 'index.js'));
    if (!await idxFile.exists()) return null;
    final text = await idxFile.readAsString();
    if (!looksLikeCatVodIndex(text)) return null;

    final name = p.basename(sourceDirPath);
    final targetDir = await _resolveTargetDir(_safeSlug(name), sandboxBaseOverride: sandboxBaseOverride);
    await _copyDirRecursive(Directory(sourceDirPath), targetDir);

    return ToolkitResourceEntry(
      id: TvBoxLiveParser.stableId('tvbox_cat', targetDir.path),
      kind: 'tvbox_cat',
      title: name,
      baseUrl: targetDir.path,
      group: 'CatVod 猫源',
    );
  }

  /// 从远程订阅链接（index.js.md5 / index.js.gz / index.js / .zip）下载、解压并落盘至沙箱
  static Future<ToolkitResourceEntry?> tryImportRemoteUrl(
    String rawUrl, {
    String? customTitle,
    String? sandboxBaseOverride,
    RemoteBytesFetcher? fetcher,
  }) async {
    final cleanUrl = rawUrl.trim();
    final uri = Uri.tryParse(cleanUrl);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) {
      throw const FormatException('请输入有效的 http/https 猫源订阅链接');
    }

    final load = fetcher ?? _defaultFetchBytes;
    final lowerPath = uri.path.toLowerCase();

    if (lowerPath.endsWith('.zip')) {
      final zipBytes = await load(uri);
      if (zipBytes == null || zipBytes.isEmpty) {
        throw StateError('无法下载猫源 ZIP 包: $cleanUrl');
      }
      final archive = ZipDecoder().decodeBytes(zipBytes);
      final baseName = p.basenameWithoutExtension(uri.pathSegments.isNotEmpty ? uri.pathSegments.last : 'catvod');
      final entry = await tryImportZip('$baseName.zip', archive, sandboxBaseOverride: sandboxBaseOverride);
      if (entry == null) return null;
      final title = (customTitle ?? '').trim();
      return title.isEmpty
          ? entry
          : ToolkitResourceEntry(
              id: entry.id,
              kind: entry.kind,
              title: title,
              baseUrl: entry.baseUrl,
              group: entry.group,
            );
    }

    String? expectedMd5;
    List<int>? rawGzBytes;
    List<int>? jsBytes;

    if (lowerPath.endsWith('.md5')) {
      final md5Bytes = await load(uri);
      if (md5Bytes == null || md5Bytes.isEmpty) {
        throw StateError('无法获取猫源 MD5 文件: $cleanUrl');
      }
      final md5Text = utf8.decode(md5Bytes, allowMalformed: true);
      expectedMd5 = RegExp(r'\b[0-9a-fA-F]{32}\b').firstMatch(md5Text)?.group(0)?.toLowerCase();

      final stripped = cleanUrl.replaceFirst(RegExp(r'\.md5$', caseSensitive: false), '');
      final baseJsUri = stripped.toLowerCase().endsWith('.js')
          ? Uri.parse(stripped)
          : uri.resolve('index.js');
      final gzUri = Uri.parse('${baseJsUri.toString()}.gz');

      rawGzBytes = await load(gzUri);
      if (rawGzBytes != null && rawGzBytes.isNotEmpty) {
        jsBytes = _decodeGzOrPlainJs(rawGzBytes);
      }
      jsBytes ??= await load(baseJsUri);
      if (jsBytes == null || jsBytes.isEmpty) {
        throw StateError('无法下载猫源包: ${gzUri.toString()} 或 ${baseJsUri.toString()}');
      }
      if (expectedMd5 != null) {
        final jsMd5 = md5.convert(jsBytes).toString().toLowerCase();
        final gzMd5 = rawGzBytes != null ? md5.convert(rawGzBytes).toString().toLowerCase() : '';
        if (jsMd5 != expectedMd5 && gzMd5 != expectedMd5) {
          throw StateError('猫源 MD5 校验失败（期望 $expectedMd5）');
        }
      }
    } else if (lowerPath.endsWith('.gz')) {
      rawGzBytes = await load(uri);
      if (rawGzBytes == null || rawGzBytes.isEmpty) {
        throw StateError('无法下载猫源压缩包: $cleanUrl');
      }
      jsBytes = _decodeGzOrPlainJs(rawGzBytes);
    } else {
      jsBytes = await load(uri);
    }

    if (jsBytes == null || jsBytes.isEmpty) {
      throw StateError('猫源脚本内容为空: $cleanUrl');
    }
    final jsText = utf8.decode(jsBytes, allowMalformed: true);
    if (!looksLikeCatVodIndex(jsText)) {
      throw StateError('下载的脚本不包含标准 CatVod start() / catServerFactory 导出');
    }

    final configBytes = await load(uri.resolve('index.config.js'));
    final slug = _safeSlug('${uri.host}_${TvBoxLiveParser.stableId('cat_url', cleanUrl).substring(0, 8)}');
    final targetDir = await _resolveTargetDir(slug, sandboxBaseOverride: sandboxBaseOverride);

    await File(p.join(targetDir.path, 'index.js')).writeAsBytes(jsBytes, flush: true);
    if (configBytes != null && configBytes.isNotEmpty) {
      await File(p.join(targetDir.path, 'index.config.js')).writeAsBytes(configBytes, flush: true);
    }
    await File(p.join(targetDir.path, '.subscription.json')).writeAsString(
      jsonEncode({
        'url': cleanUrl,
        if (expectedMd5 != null) 'md5': expectedMd5,
        'updatedAt': DateTime.now().toIso8601String(),
      }),
      flush: true,
    );

    final fallbackTitle = _inferRemoteTitle(uri);
    final title = (customTitle ?? '').trim().isNotEmpty ? customTitle!.trim() : fallbackTitle;
    return ToolkitResourceEntry(
      id: TvBoxLiveParser.stableId('tvbox_cat', targetDir.path),
      kind: 'tvbox_cat',
      title: title,
      baseUrl: targetDir.path,
      group: 'CatVod 猫源',
    );
  }

  static List<int>? _decodeGzOrPlainJs(List<int> bytes) {
    try {
      return gzip.decode(bytes);
    } catch (_) {
      final text = utf8.decode(bytes, allowMalformed: true);
      return looksLikeCatVodIndex(text) ? bytes : null;
    }
  }

  static String _inferRemoteTitle(Uri uri) {
    final segs = uri.pathSegments.where((s) => s.trim().isNotEmpty).toList();
    if (segs.length >= 2) {
      return '${uri.host} · ${segs[segs.length - 2]}';
    }
    return uri.host;
  }

  static Future<List<int>?> _defaultFetchBytes(Uri uri) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.getUrl(uri);
      req.followRedirects = true;
      req.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36');
      final res = await req.close().timeout(const Duration(seconds: 25));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        await res.drain<void>();
        return null;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in res) {
        builder.add(chunk);
      }
      return builder.takeBytes();
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static Future<Directory> _resolveTargetDir(String slug, {String? sandboxBaseOverride}) async {
    final base = sandboxBaseOverride?.trim().isNotEmpty == true
        ? sandboxBaseOverride!.trim()
        : (EngineFileSystemBridge.persistentRootDirectory ?? Directory.systemTemp.path);
    final dir = Directory(p.join(base, 'rules', 'CatVodHub', slug));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  static Future<void> _copyDirRecursive(Directory src, Directory dst) async {
    await for (final entity in src.list(followLinks: false)) {
      final base = p.basename(entity.path);
      if (entity is Directory) {
        if (base == '.git' || base == 'data') continue;
        final sub = Directory(p.join(dst.path, base));
        if (!await sub.exists()) await sub.create(recursive: true);
        await _copyDirRecursive(entity, sub);
      } else if (entity is File) {
        await entity.copy(p.join(dst.path, base));
      }
    }
  }

  static String _safeSlug(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[^a-zA-Z0-9_\u4e00-\u9fff-]+'), '_').trim();
    return cleaned.isEmpty ? 'cat_src' : cleaned;
  }
}
