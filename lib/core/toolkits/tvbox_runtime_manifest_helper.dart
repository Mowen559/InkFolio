import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;

/// 外置编译依赖仓库 `tvbox-runtime-manifest.json` 校验与多镜像/离线包安装助手
class TvboxRuntimeManifestHelper {
  TvboxRuntimeManifestHelper._();

  static const int schemaVersion = 1;
  static const Set<String> allowedLicenses = {
    'MIT',
    'Apache-2.0',
    'BSD-2-Clause',
    'BSD-3-Clause',
    'ISC',
    'GPL-2.0-with-classpath-exception',
  };
  static final RegExp _forbiddenPattern = RegExp(r'shell-real|misatv|commercial-source|tvbox-rules', caseSensitive: false);
  static final RegExp _shaHexPattern = RegExp(r'^[a-f0-9]{64}$');

  static ({bool valid, List<String> errors}) validateManifest(Map<String, dynamic> manifest) {
    final errors = <String>[];
    if (manifest['schemaVersion'] != schemaVersion) {
      errors.add('schemaVersion 必须为 $schemaVersion');
    }
    if ('${manifest['version'] ?? ''}'.trim().isEmpty) {
      errors.add('缺少 version 字段');
    }
    if (manifest['mirrors'] is! List) {
      errors.add('mirrors 必须为数组');
    }
    final comps = manifest['components'];
    if (comps is! List || comps.isEmpty) {
      errors.add('components 不能为空');
    } else {
      for (var i = 0; i < comps.length; i++) {
        final raw = comps[i];
        if (raw is! Map) {
          errors.add('components[$i] 必须为对象');
          continue;
        }
        final id = '${raw['id'] ?? ''}'.trim();
        final url = '${raw['url'] ?? ''}'.trim();
        final license = '${raw['license'] ?? ''}'.trim();
        final sha = '${raw['sha256'] ?? ''}'.trim().toLowerCase();
        final platforms = raw['platforms'] is List ? (raw['platforms'] as List).map((e) => '$e'.toLowerCase()).toList() : <String>[];
        if (id.isEmpty || url.isEmpty) errors.add('components[$i] 缺少 id 或 url');
        if (_forbiddenPattern.hasMatch(id) || _forbiddenPattern.hasMatch(url)) {
          errors.add('components[$i] 含有禁止的闭源壳或内置源标识: $id');
        }
        if (!allowedLicenses.contains(license)) errors.add('components[$i] 协议 $license 不在白名单内');
        if (!_shaHexPattern.hasMatch(sha)) errors.add('components[$i] sha256 格式不合法');
        if (platforms.isEmpty) errors.add('components[$i] platforms 不能为空');
        if (platforms.contains('ios') && raw['textOnly'] != true) {
          errors.add('components[$i] 目标含 ios 时必须声明 textOnly=true');
        }
      }
    }
    return (valid: errors.isEmpty, errors: errors);
  }

  static List<String> buildMirrorCandidateUrls(Map<String, dynamic> manifest, Map<String, dynamic> component) {
    final out = <String>[];
    final primary = '${component['url'] ?? ''}'.trim();
    if (primary.isNotEmpty) out.add(primary);
    final relPath = ('${component['mirrorPath'] ?? ''}'.trim().isNotEmpty
            ? '${component['mirrorPath']}'
            : primary.replaceFirst(RegExp(r'^https?://[^/]+/'), ''))
        .replaceFirst(RegExp(r'^/+'), '');
    final mirrors = manifest['mirrors'] is List ? manifest['mirrors'] as List : const [];
    for (final m in mirrors) {
      final base = '$m'.trim().replaceAll(RegExp(r'/+$'), '');
      if (base.isEmpty || relPath.isEmpty) continue;
      final candidate = '$base/$relPath';
      if (!out.contains(candidate)) out.add(candidate);
    }
    return out;
  }

  static Future<Map<String, dynamic>> installFromOfflineZip({
    required File zipFile,
    required Map<String, dynamic> component,
    required Directory targetDir,
    bool isIosPlatform = false,
  }) async {
    final id = '${component['id'] ?? ''}'.trim();
    if (isIosPlatform && component['textOnly'] != true) {
      return {'ok': false, 'message': 'iOS 沙箱禁止安装未签名原生二进制依赖（仅允许纯文本脚本库）'};
    }
    if (!await zipFile.exists()) {
      return {'ok': false, 'message': '离线包文件不存在: ${zipFile.path}'};
    }
    final bytes = await zipFile.readAsBytes();
    final actualSha = sha256.convert(bytes).toString().toLowerCase();
    final expectedSha = '${component['sha256'] ?? ''}'.trim().toLowerCase();
    if (!_shaHexPattern.hasMatch(expectedSha) || actualSha != expectedSha) {
      return {'ok': false, 'message': 'SHA-256 校验失败 (expected=$expectedSha, actual=$actualSha)'};
    }

    final urlStr = '${component['url'] ?? ''}'.trim();
    final isSingleJar = urlStr.toLowerCase().endsWith('.jar') || zipFile.path.toLowerCase().endsWith('.jar') || id == 'tvbox-jar-shims';
    if (isSingleJar) {
      await targetDir.create(recursive: true);
      final urlLast = urlStr.split('/').last.trim();
      final jarName = urlLast.toLowerCase().endsWith('.jar') ? urlLast : '$id.jar';
      final dest = File(p.join(targetDir.path, jarName));
      await dest.writeAsBytes(bytes, flush: true);
      return {'ok': true, 'id': id, 'targetDir': targetDir.path, 'jarPath': dest.path, 'sha256': actualSha};
    }

    final staging = Directory('${targetDir.path}.staging');
    if (await staging.exists()) await staging.delete(recursive: true);
    await staging.create(recursive: true);
    try {
      final legalNoticeEntry = component['requiresLegalDir'] == true
          ? '${component['legalNoticeEntry'] ?? 'legal'}'.trim()
          : null;
      final zipPath = zipFile.path;
      final stagingPath = staging.path;
      final missingLegal = await Isolate.run<String?>(() {
        final fileBytes = File(zipPath).readAsBytesSync();
        final archive = ZipDecoder().decodeBytes(fileBytes);
        final rootNorm = p.normalize(stagingPath);
        for (final file in archive.files) {
          final cleanName = file.name.replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');
          if (cleanName.isEmpty || cleanName.contains('..')) continue;
          final destPath = p.normalize(p.join(rootNorm, cleanName));
          if (!p.isWithin(rootNorm, destPath) && destPath != rootNorm) continue;
          if (file.isFile) {
            final f = File(destPath);
            f.parent.createSync(recursive: true);
            f.writeAsBytesSync(file.content as List<int>, flush: true);
          } else {
            Directory(destPath).createSync(recursive: true);
          }
        }
        if (legalNoticeEntry != null && legalNoticeEntry.isNotEmpty) {
          final legalPath = p.join(stagingPath, legalNoticeEntry);
          if (!FileSystemEntity.isDirectorySync(legalPath) && !FileSystemEntity.isFileSync(legalPath)) {
            return legalNoticeEntry;
          }
        }
        return null;
      });
      if (missingLegal != null) {
        await staging.delete(recursive: true);
        return {'ok': false, 'message': '缺少必须随附的开源许可目录或声明文件: $missingLegal'};
      }
      await File(p.join(stagingPath, '.installed.sha256')).writeAsString(actualSha, flush: true);
      if (await targetDir.exists()) await targetDir.delete(recursive: true);
      await targetDir.parent.create(recursive: true);
      await staging.rename(targetDir.path);
      return {'ok': true, 'id': id, 'targetDir': targetDir.path, 'sha256': actualSha};
    } catch (e) {
      if (await staging.exists()) await staging.delete(recursive: true);
      return {'ok': false, 'message': '解压或校验离线包失败: $e'};
    }
  }

  static Future<bool> _isComponentAlreadyInstalled(Map<String, dynamic> component, Directory targetDir) async {
    final expectedSha = '${component['sha256'] ?? ''}'.trim().toLowerCase();
    if (!_shaHexPattern.hasMatch(expectedSha) || !await targetDir.exists()) return false;
    final urlStr = '${component['url'] ?? ''}'.trim();
    final id = '${component['id'] ?? ''}'.trim();
    if (urlStr.toLowerCase().endsWith('.jar') || id == 'tvbox-jar-shims') {
      final urlLast = urlStr.split('/').last.trim();
      final jarName = urlLast.toLowerCase().endsWith('.jar') ? urlLast : '$id.jar';
      final dest = File(p.join(targetDir.path, jarName));
      if (!await dest.exists()) return false;
      final actual = sha256.convert(await dest.readAsBytes()).toString().toLowerCase();
      return actual == expectedSha;
    }
    final stamp = File(p.join(targetDir.path, '.installed.sha256'));
    if (!await stamp.exists()) return false;
    if ((await stamp.readAsString()).trim().toLowerCase() != expectedSha) return false;
    if (component['requiresLegalDir'] == true) {
      final legalEntry = '${component['legalNoticeEntry'] ?? 'legal'}'.trim();
      final legalPath = p.join(targetDir.path, legalEntry);
      if (!FileSystemEntity.isDirectorySync(legalPath) && !FileSystemEntity.isFileSync(legalPath)) return false;
    }
    return true;
  }

  static Future<Map<String, dynamic>> installFromMirrors({
    required Dio dio,
    required Map<String, dynamic> manifest,
    required Map<String, dynamic> component,
    required Directory targetDir,
    bool isIosPlatform = false,
    void Function(int received, int total, String label, String phase)? onProgress,
  }) async {
    final check = validateManifest(manifest);
    if (!check.valid) {
      return {'ok': false, 'message': 'Manifest 校验失败: ${check.errors.join("; ")}'};
    }
    if (isIosPlatform && component['textOnly'] != true) {
      return {'ok': false, 'message': 'iOS 沙箱禁止下载原生二进制依赖'};
    }
    final cid = '${component['id'] ?? 'runtime'}'.trim();
    if (await _isComponentAlreadyInstalled(component, targetDir)) {
      return {'ok': true, 'id': cid, 'targetDir': targetDir.path, 'cached': true};
    }
    final urls = buildMirrorCandidateUrls(manifest, component);
    if (urls.isEmpty) return {'ok': false, 'message': '未提供可用的镜像下载地址'};
    final primary = urls.first;
    final expanded = <String>{
      ...urls.where((u) => u.contains('gh-proxy.com')),
      if (!urls.any((u) => u.contains('gh-proxy.com')) && (primary.startsWith('https://github.com/') || primary.startsWith('https://raw.githubusercontent.com/')))
        'https://gh-proxy.com/$primary',
      ...urls.where((u) => !u.contains('gh-proxy.com')),
    }.toList();

    final urlStr = '${component['url'] ?? ''}'.trim().toLowerCase();
    final tmpZip = File('${targetDir.path}.download.${urlStr.endsWith('.jar') ? 'jar' : 'zip'}.tmp');
    await tmpZip.parent.create(recursive: true);
    Object? lastErr;
    for (final url in expanded) {
      try {
        if (await tmpZip.exists()) await tmpZip.delete();
        onProgress?.call(0, -1, cid, '正在连接 $cid');
        var lastEmitMs = 0;
        await dio.download(
          url,
          tmpZip.path,
          options: Options(receiveTimeout: const Duration(minutes: 5)),
          onReceiveProgress: (received, total) {
            final now = DateTime.now().millisecondsSinceEpoch;
            if (now - lastEmitMs >= 120 || (total > 0 && received >= total)) {
              lastEmitMs = now;
              onProgress?.call(received, total, cid, '正在下载 $cid');
            }
          },
        );
        if (!await tmpZip.exists() || await tmpZip.length() == 0) continue;
        final totalLen = await tmpZip.length();
        onProgress?.call(totalLen, totalLen, cid, '正在校验解压 $cid');
        final res = await installFromOfflineZip(zipFile: tmpZip, component: component, targetDir: targetDir, isIosPlatform: isIosPlatform);
        if (await tmpZip.exists()) await tmpZip.delete();
        if (res['ok'] == true) return {...res, 'usedUrl': url};
        lastErr = res['message'];
      } catch (e) {
        lastErr = e;
        if (await tmpZip.exists()) await tmpZip.delete();
      }
    }
    if (await tmpZip.exists()) await tmpZip.delete();
    return {'ok': false, 'message': '所有镜像下载均失败，请改用本地离线 .zip 导入: $lastErr'};
  }

  static Map<String, dynamic>? _decodeJsonMap(dynamic raw) {
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is String) {
      final clean = raw.replaceFirst('\uFEFF', '').trim();
      if (clean.startsWith('{')) {
        try {
          final decoded = jsonDecode(clean);
          if (decoded is Map) return Map<String, dynamic>.from(decoded);
        } catch (_) {}
      }
    }
    return null;
  }

  static Future<Map<String, dynamic>> fetchAndInstallDefaultBundle({
    required Dio dio,
    required Directory runtimeRoot,
    required String platform,
    String manifestUrl = 'https://gh-proxy.com/https://raw.githubusercontent.com/Mowen559/lib/main/tvbox/tvbox-runtime-manifest.json',
    bool skipJvmIfReady = false,
    void Function(int received, int total, String label, String phase)? onProgress,
  }) async {
    onProgress?.call(0, -1, 'tvbox-runtime-manifest', '正在拉取运行时清单');
    final candidates = <String>[
      if (manifestUrl.trim().isNotEmpty) manifestUrl.trim(),
      if (manifestUrl.contains('raw.githubusercontent.com') && !manifestUrl.contains('gh-proxy.com'))
        'https://gh-proxy.com/${manifestUrl.trim()}',
      'https://fastly.jsdelivr.net/gh/Mowen559/lib@main/tvbox/tvbox-runtime-manifest.json',
      'https://gcore.jsdelivr.net/gh/Mowen559/lib@main/tvbox/tvbox-runtime-manifest.json',
      'https://gh-proxy.com/https://raw.githubusercontent.com/Mowen559/lib/main/tvbox/tvbox-runtime-manifest.json',
      'https://raw.githubusercontent.com/Mowen559/lib/main/tvbox/tvbox-runtime-manifest.json',
    ];
    Map<String, dynamic>? manifest;
    Object? lastErr;
    for (final url in candidates.toSet()) {
      try {
        final resp = await dio.get<dynamic>(
          url,
          options: Options(responseType: ResponseType.plain, sendTimeout: const Duration(seconds: 10), receiveTimeout: const Duration(seconds: 15)),
        );
        final parsed = _decodeJsonMap(resp.data);
        if (parsed != null) {
          manifest = parsed;
          break;
        }
        lastErr = '响应内容不是有效 JSON 清单 ($url)';
      } catch (e) {
        lastErr = e;
      }
    }
    if (manifest == null) return {'ok': false, 'message': '拉取外置依赖清单失败: $lastErr'};
    final valid = validateManifest(manifest);
    if (!valid.valid) return {'ok': false, 'message': '清单校验失败: ${valid.errors.join("; ")}'};

    final isIos = platform.toLowerCase() == 'ios';
    final installed = <String>[];
    final skipped = <String>[];
    final comps = (manifest['components'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
      ..sort((a, b) => ('${a['id']}'.startsWith('tvbox-jvm') ? 1 : 0).compareTo('${b['id']}'.startsWith('tvbox-jvm') ? 1 : 0));
    if (!isIos && (platform == 'windows' || platform == 'macos' || platform == 'linux')) {
      final depsRes = await _installPcDepsJarIfDeclared(dio: dio, runtimeRoot: runtimeRoot, onProgress: onProgress);
      if (depsRes != null) installed.add(depsRes);
    }
    for (final c in comps) {
      if ('${c['tier'] ?? 'P0'}'.toUpperCase() == 'P2') continue;
      final plats = c['platforms'] is List ? (c['platforms'] as List).map((e) => '$e'.toLowerCase()).toList() : <String>[];
      if (!plats.contains(platform.toLowerCase())) continue;
      final cid = '${c['id'] ?? ''}';
      if (isIos && c['textOnly'] != true) {
        skipped.add(cid);
        continue;
      }
      if (skipJvmIfReady && cid.startsWith('tvbox-jvm')) {
        skipped.add(cid);
        continue;
      }
      final folderName = cid.startsWith('tvbox-jvm') ? 'tvbox-jvm' : cid;
      final r = await installFromMirrors(
        dio: dio,
        manifest: manifest,
        component: c,
        targetDir: Directory(p.join(runtimeRoot.path, folderName)),
        isIosPlatform: isIos,
        onProgress: onProgress,
      );
      if (r['ok'] != true) return r;
      installed.add(cid);
    }
    final lowerPlat = platform.toLowerCase();
    final hasManagedJvm = isIos ||
        lowerPlat == 'android' ||
        comps.any((c) {
          final plats = c['platforms'] is List ? (c['platforms'] as List).map((e) => '$e'.toLowerCase()).toList() : <String>[];
          return plats.contains(lowerPlat) && '${c['id'] ?? ''}'.toLowerCase().startsWith('tvbox-jvm');
        });
    final warning = hasManagedJvm
        ? ''
        : (lowerPlat == 'macos'
            ? '当前清单暂无 macOS 托管 JRE 包；若系统未安装 Java 17+，可执行 brew install openjdk@17 或导入离线包。'
            : '当前清单暂无 Linux 托管 JRE 包；若系统未安装 Java 17+，请通过系统包管理器安装 OpenJDK 17 或导入离线包。');
    return {
      'ok': true,
      'installed': installed,
      'skipped': skipped,
      if (warning.isNotEmpty) 'warning': warning,
      'message': warning.isEmpty
          ? '已校验并安装: ${installed.join(", ")}'
          : '已校验并安装: ${installed.join(", ")}（$warning）',
    };
  }

  static Future<String?> _installPcDepsJarIfDeclared({
    required Dio dio,
    required Directory runtimeRoot,
    void Function(int received, int total, String label, String phase)? onProgress,
  }) async {
    final dest = File(p.join(runtimeRoot.path, 'tvbox-runtime-deps-jvm.jar'));
    try {
      Map<String, dynamic>? mf;
      for (final mfUrl in const [
        'https://fastly.jsdelivr.net/gh/Mowen559/lib@main/tvbox/manifest.json',
        'https://gh-proxy.com/https://raw.githubusercontent.com/Mowen559/lib/main/tvbox/manifest.json',
        'https://raw.githubusercontent.com/Mowen559/lib/main/tvbox/manifest.json',
      ]) {
        try {
          final resp = await dio.get<dynamic>(mfUrl,
              options: Options(responseType: ResponseType.plain, sendTimeout: const Duration(seconds: 10), receiveTimeout: const Duration(seconds: 15)));
          mf = _decodeJsonMap(resp.data);
          if (mf != null) break;
        } catch (_) {}
      }
      if (mf == null || mf['pc'] is! Map) return null;
      final pc = Map<String, dynamic>.from(mf['pc'] as Map);
      final expectedSha = '${pc['sha256'] ?? ''}'.trim().toLowerCase();
      if (!_shaHexPattern.hasMatch(expectedSha)) return null;
      if (await dest.exists() && sha256.convert(await dest.readAsBytes()).toString().toLowerCase() == expectedSha) {
        return 'tvbox-runtime-deps-jvm';
      }
      final rawUrl = '${pc['rawUrl'] ?? ''}'.trim();
      final cdnUrl = '${pc['cdnUrl'] ?? ''}'.trim();
      final dlCandidates = [
        if (rawUrl.isNotEmpty) 'https://gh-proxy.com/$rawUrl',
        if (rawUrl.isNotEmpty) rawUrl,
        if (cdnUrl.isNotEmpty) cdnUrl,
      ];
      final tmpDest = File('${dest.path}.tmp');
      await dest.parent.create(recursive: true);
      for (final u in dlCandidates) {
        if (!u.startsWith('http')) continue;
        try {
          if (await tmpDest.exists()) await tmpDest.delete();
          onProgress?.call(0, -1, 'tvbox-runtime-deps-jvm', '正在连接公共库');
          var lastEmitMs = 0;
          await dio.download(
            u,
            tmpDest.path,
            options: Options(receiveTimeout: const Duration(minutes: 4)),
            onReceiveProgress: (received, total) {
              final now = DateTime.now().millisecondsSinceEpoch;
              if (now - lastEmitMs >= 120 || (total > 0 && received >= total)) {
                lastEmitMs = now;
                onProgress?.call(received, total, 'tvbox-runtime-deps-jvm', '正在下载公共库');
              }
            },
          );
          if (await tmpDest.exists()) {
            final bytes = await tmpDest.readAsBytes();
            if (sha256.convert(bytes).toString().toLowerCase() == expectedSha) {
              if (await dest.exists()) await dest.delete();
              await tmpDest.rename(dest.path);
              return 'tvbox-runtime-deps-jvm';
            }
            await tmpDest.delete();
          }
        } catch (_) {
          if (await tmpDest.exists()) await tmpDest.delete();
        }
      }
    } catch (_) {}
    return null;
  }
}
