import 'dart:io';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import '../engine/bridge/engine_filesystem_bridge.dart';

/// 中立沙箱文件原语：向工具包 DSL 提供通用的远程下载、Gzip/Zip 解压、MD5 校验与安全读写能力
/// 零任何特定业务或规则协议硬编码
class NeutralSandboxFileBridge {
  NeutralSandboxFileBridge._();

  static Future<dynamic> execute(Map<String, dynamic> step, Dio dio) async {
    final action = '${step['action'] ?? 'fetch'}'.trim();
    if (action == 'readText') {
      final dirPath = '${step['dirPath'] ?? ''}'.trim();
      final fileName = p.basename('${step['fileName'] ?? ''}'.trim());
      if (dirPath.isEmpty || fileName.isEmpty) return '';
      final file = File(p.join(dirPath, fileName));
      if (!await file.exists()) return '';
      final text = await file.readAsString();
      final maxChars = int.tryParse('${step['maxChars'] ?? 8192}') ?? 8192;
      return text.length > maxChars ? text.substring(0, maxChars) : text;
    }

    final dirName = _sanitizeDirName('${step['dirName'] ?? 'sandbox_files'}');
    final rootBase = EngineFileSystemBridge.persistentRootDirectory ?? Directory.systemTemp.path;
    final targetDir = Directory(p.join(rootBase, 'rules', dirName));
    if (!await targetDir.exists()) await targetDir.create(recursive: true);

    if (action == 'unzipUrl') {
      final url = '${step['url'] ?? ''}'.trim();
      final raw = await _download(dio, url);
      if (raw == null || raw.isEmpty) throw StateError('下载失败: $url');
      final archive = ZipDecoder().decodeBytes(raw);
      final written = <String>[];
      for (final f in archive.files) {
        if (!f.isFile) continue;
        final norm = f.name.replaceAll('\\', '/');
        if (norm.contains('..')) continue;
        final outFile = File(p.join(targetDir.path, norm.replaceAll('/', Platform.pathSeparator)));
        await outFile.parent.create(recursive: true);
        await outFile.writeAsBytes(f.content as List<int>, flush: true);
        written.add(norm);
      }
      return {'dirPath': targetDir.path, 'files': written};
    }

    final url = '${step['url'] ?? ''}'.trim();
    final fallbackUrl = '${step['fallbackUrl'] ?? ''}'.trim();
    final fileName = p.basename('${step['fileName'] ?? 'index.js'}'.trim());
    final gunzip = step['gunzip'] == true;
    final expectedMd5 = '${step['expectedMd5'] ?? ''}'.trim().toLowerCase();
    final optional = step['optional'] == true;

    List<int>? rawBytes = url.isNotEmpty ? await _download(dio, url) : null;
    List<int>? outBytes;
    if (rawBytes != null && rawBytes.isNotEmpty) {
      outBytes = gunzip ? _tryGunzip(rawBytes) : rawBytes;
    }
    if ((outBytes == null || outBytes.isEmpty) && fallbackUrl.isNotEmpty) {
      rawBytes = await _download(dio, fallbackUrl);
      outBytes = rawBytes;
    }
    if (outBytes == null || outBytes.isEmpty) {
      if (optional) return {'dirPath': targetDir.path, 'skipped': true};
      throw StateError('无法下载文件: ${url.isNotEmpty ? url : fallbackUrl}');
    }

    if (expectedMd5.isNotEmpty) {
      final outHex = md5.convert(outBytes).toString().toLowerCase();
      final rawHex = rawBytes != null ? md5.convert(rawBytes).toString().toLowerCase() : '';
      if (outHex != expectedMd5 && rawHex != expectedMd5) {
        throw StateError('文件 MD5 校验失败（期望 $expectedMd5）');
      }
    }

    final outFile = File(p.join(targetDir.path, fileName));
    await outFile.writeAsBytes(outBytes, flush: true);
    return {
      'dirPath': targetDir.path,
      'filePath': outFile.path,
      'bytes': outBytes.length,
      'md5': md5.convert(outBytes).toString().toLowerCase(),
    };
  }

  static List<int> _tryGunzip(List<int> bytes) {
    try {
      return gzip.decode(bytes);
    } catch (_) {
      return bytes;
    }
  }

  static Future<List<int>?> _download(Dio dio, String url) async {
    try {
      final resp = await dio.get<List<int>>(
        url,
        options: Options(
          responseType: ResponseType.bytes,
          followRedirects: true,
          receiveTimeout: const Duration(seconds: 25),
          sendTimeout: const Duration(seconds: 15),
          headers: const {'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36'},
          validateStatus: (s) => s != null && s >= 200 && s < 300,
        ),
      );
      return resp.data;
    } catch (_) {
      return null;
    }
  }

  static String _sanitizeDirName(String raw) {
    final parts = raw
        .replaceAll('\\', '/')
        .split('/')
        .map((s) => s.replaceAll(RegExp(r'[^a-zA-Z0-9_\u4e00-\u9fff.-]+'), '_').trim())
        .where((s) => s.isNotEmpty && s != '.' && s != '..')
        .toList();
    return parts.isEmpty ? 'sandbox_files' : p.joinAll(parts);
  }
}
