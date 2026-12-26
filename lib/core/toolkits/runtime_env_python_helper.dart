import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'runtime_env_archive_extractor.dart';

/// PC 端 Python 便携包清单拉取、embeddable `._pth` 自修复与容错 `pip` 兜底安装器
class RuntimeEnvPythonHelper {
  RuntimeEnvPythonHelper._();

  static const String defaultManifestUrl =
      'https://gh-proxy.com/https://raw.githubusercontent.com/Mowen559/lib/main/python/python-runtime-manifest.json';
  static const String defaultMirrorIndexUrl = 'https://pypi.tuna.tsinghua.edu.cn/simple';
  static const Map<String, String> pkgAliases = {'bs4': 'beautifulsoup4'};
  static const Set<String> corePureDeps = {'requests', 'urllib3', 'beautifulsoup4', 'pyquery'};

  static bool isWindowsStoreStub(String exePath) {
    final lower = exePath.replaceAll('/', '\\').toLowerCase();
    return lower.contains(r'windowsapps\python.exe') || lower.contains(r'windowsapps\python3.exe');
  }

  /// 为 Windows embeddable Python 解注 `#import site` 并补齐 `Lib/site-packages` 搜索路径
  static Future<bool> enableEmbeddableSitePackages(Directory rootDir) async {
    if (!await rootDir.exists()) return false;
    var updated = false;
    try {
      await for (final entity in rootDir.list(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        final name = p.basename(entity.path).toLowerCase();
        if (!name.startsWith('python') || !name.endsWith('._pth')) continue;
        final raw = await entity.readAsString();
        final lines = raw.split(RegExp(r'\r?\n'));
        var changed = false;
        var hasSite = false;
        var hasSitePackages = false;
        final out = <String>[];
        for (final line in lines) {
          final trimmed = line.trim();
          if (trimmed == '#import site') {
            out.add('import site');
            hasSite = true;
            changed = true;
            continue;
          }
          if (trimmed == 'import site') hasSite = true;
          if (trimmed.toLowerCase().contains('site-packages')) hasSitePackages = true;
          out.add(line);
        }
        if (!hasSitePackages) {
          final insertIdx = out.indexWhere((l) => l.trim() == 'import site');
          if (insertIdx >= 0) {
            out.insert(insertIdx, r'Lib\site-packages');
          } else {
            out.add(r'Lib\site-packages');
          }
          changed = true;
        }
        if (!hasSite) {
          out.add('import site');
          changed = true;
        }
        if (changed) {
          await entity.writeAsString('${out.join('\n').trimRight()}\n', flush: true);
          updated = true;
        }
      }
    } catch (_) {}
    return updated;
  }

  static String resolvePlatformKey(String plat, {String? abiHint}) {
    if (plat == 'windows') return 'windows-x64';
    if (plat == 'linux') return 'linux-x64';
    if (plat == 'macos') return (abiHint ?? '').contains('arm64') ? 'macos-arm64' : 'macos-x64';
    return plat;
  }

  /// 从 `python-runtime-manifest.json` 挑选当前平台制品（兼容 `artifacts` map 与 `components` list）
  static ({List<String> urls, String sha256, String fileName})? resolveManifestArtifact(
    Map<String, dynamic> manifest,
    String platformKey,
  ) {
    Map<String, dynamic>? picked;
    final artifacts = manifest['artifacts'];
    if (artifacts is Map && artifacts[platformKey] is Map) {
      picked = Map<String, dynamic>.from(artifacts[platformKey] as Map);
    } else if (manifest['components'] is List) {
      for (final raw in manifest['components'] as List) {
        if (raw is! Map) continue;
        final m = Map<String, dynamic>.from(raw);
        final plats = m['platforms'] is List ? (m['platforms'] as List).map((e) => '$e').toList() : const <String>[];
        if (plats.isEmpty || plats.contains(platformKey)) {
          picked = m;
          break;
        }
      }
    }
    if (picked == null) return null;
    final primary = '${picked['url'] ?? ''}'.trim();
    final backups = picked['backupUrls'] is List
        ? (picked['backupUrls'] as List).map((e) => '$e'.trim()).where((s) => s.startsWith('http')).toList()
        : const <String>[];
    final urls = <String>{if (primary.startsWith('http')) primary, ...backups}.toList();
    if (urls.isEmpty) return null;
    final uri = Uri.tryParse(urls.first);
    final fileName = (uri != null && uri.pathSegments.isNotEmpty) ? uri.pathSegments.last : 'python-runtime.zip';
    return (urls: urls, sha256: '${picked['sha256'] ?? ''}'.trim().toLowerCase(), fileName: fileName);
  }

  /// 从 manifest JSON 拉取对应平台预装 Python 压缩包并校验 sha256 + 解压启用 `._pth`
  static Future<Map<String, dynamic>> downloadAndInstallFromManifest({
    required Dio client,
    required String manifestUrl,
    required Directory targetDir,
    required String platformKey,
    void Function(int received, int total, String label, String phase)? onProgress,
    String? targetAbiOverride,
  }) async {
    onProgress?.call(0, -1, 'python-runtime-manifest', '正在拉取 Python 清单');
    final mResp = await client.get<String>(manifestUrl, options: Options(responseType: ResponseType.plain));
    final decoded = jsonDecode(mResp.data ?? '');
    if (decoded is! Map) {
      return {'ok': false, 'runtimeId': 'python', 'message': 'Python 运行时清单格式无效'};
    }
    final artifact = resolveManifestArtifact(Map<String, dynamic>.from(decoded), platformKey);
    if (artifact == null) {
      return {'ok': false, 'runtimeId': 'python', 'message': '清单中未找到适配 $platformKey 的预装 Python 包'};
    }

    Object? lastErr;
    for (final url in artifact.urls) {
      try {
        final resp = await client.get<List<int>>(
          url,
          options: Options(responseType: ResponseType.bytes, followRedirects: true),
          onReceiveProgress: (r, t) => onProgress?.call(r, t, artifact.fileName, '正在下载预装 Python'),
        );
        final bytes = resp.data;
        if (bytes == null || bytes.isEmpty) continue;
        if (artifact.sha256.isNotEmpty) {
          final actual = sha256.convert(bytes).toString().toLowerCase();
          if (actual != artifact.sha256) {
            lastErr = 'sha256 校验不一致（expected=${artifact.sha256.substring(0, 8)}）';
            continue;
          }
        }
        onProgress?.call(bytes.length, bytes.length, artifact.fileName, '正在解压并启用 site-packages');
        final installedPath = await RuntimeEnvArchiveExtractor.extractAndPick(
          runtimeId: 'python',
          bytes: bytes,
          fileName: artifact.fileName,
          targetDir: targetDir,
          targetAbiOverride: targetAbiOverride,
        );
        await enableEmbeddableSitePackages(targetDir);
        return {'ok': true, 'installedPath': installedPath, 'fileName': artifact.fileName};
      } catch (e) {
        lastErr = e;
      }
    }
    return {'ok': false, 'runtimeId': 'python', 'message': '预装 Python 下载失败（请确认清单与制品已上传至 lib 仓库）: $lastErr'};
  }

  /// 分层容错 `pip` 兜底安装（不盲目 `--upgrade`，支持 `ensurepip`、`--user`、镜像回退与 PEP 668 提示）
  static Future<Map<String, dynamic>> installPythonDepsResilient({
    required String exe,
    required List<String> targetPkgs,
    String? indexUrl,
    required Future<({int exitCode, String stdout, String stderr})> Function(String exe, List<String> args) runner,
    Future<Map<String, dynamic>> Function()? onRefreshProbe,
    bool enableSiteFix = true,
  }) async {
    final cleanExe = exe.trim();
    if (cleanExe.isEmpty) {
      return {'ok': false, 'runtimeId': 'python', 'message': '当前平台未发现本机 Python 可执行程序，无法执行 pip 安装'};
    }
    if (isWindowsStoreStub(cleanExe)) {
      return {
        'ok': false,
        'runtimeId': 'python',
        'message': '检测到微软商店空壳 python.exe，请改用 lib 仓库预装包或安装官方 Python 3.10+',
      };
    }
    if (enableSiteFix && Platform.isWindows) {
      await enableEmbeddableSitePackages(File(cleanExe).parent);
    }

    // 1. 自检 pip 是否存在，缺失则尝试 ensurepip
    var pipCheck = await runner(cleanExe, const ['-m', 'pip', '--version']);
    if (pipCheck.exitCode != 0 && '${pipCheck.stderr}${pipCheck.stdout}'.toLowerCase().contains('no module named pip')) {
      final boot = await runner(cleanExe, const ['-m', 'ensurepip', '--upgrade']);
      if (boot.exitCode == 0) pipCheck = await runner(cleanExe, const ['-m', 'pip', '--version']);
      if (pipCheck.exitCode != 0) {
        return {
          'ok': false,
          'runtimeId': 'python',
          'message': '当前 Python 缺少 pip（Windows 嵌入式绿包默认不含 pip），推荐改用 lib 仓库预装完整包',
        };
      }
    }

    // 2. 纯 Python 核心库优先，C 扩展可选库独立逐个安装，单个失败不拖垮全部
    final cleanIndex = (indexUrl ?? '').trim();
    final mirrors = <String>[
      if (cleanIndex.startsWith('http://') || cleanIndex.startsWith('https://')) cleanIndex,
      if (cleanIndex != defaultMirrorIndexUrl) defaultMirrorIndexUrl,
    ];
    final ordered = [
      ...targetPkgs.where(corePureDeps.contains),
      ...targetPkgs.where((p) => !corePureDeps.contains(p)),
    ];

    final installed = <String>[];
    final failed = <String, String>{};
    var useUserFlag = false;

    for (final pkg in ordered) {
      var ok = false;
      var lastErr = '';
      for (final mirror in (mirrors.isEmpty ? const [''] : mirrors)) {
        final args = <String>[
          '-m',
          'pip',
          'install',
          if (useUserFlag) '--user',
          '--disable-pip-version-check',
          pkg,
          if (mirror.isNotEmpty) ...['-i', mirror],
        ];
        final res = await runner(cleanExe, args);
        if (res.exitCode == 0) {
          ok = true;
          break;
        }
        final combined = '${res.stderr}\n${res.stdout}'.trim();
        lastErr = combined.isNotEmpty ? combined.split('\n').last.trim() : 'exitCode=${res.exitCode}';
        if (combined.toLowerCase().contains('externally-managed-environment')) {
          return {
            'ok': false,
            'runtimeId': 'python',
            'installed': installed,
            'failed': {...failed, pkg: 'PEP 668 系统受管环境'},
            'message': '系统 Python 受 PEP 668 保护禁止直接 pip，请使用独立 venv 或 lib 仓库预装 Python 包',
          };
        }
        if (!useUserFlag && RegExp(r'permissionerror|access is denied|read-only', caseSensitive: false).hasMatch(combined)) {
          useUserFlag = true;
          final retry = await runner(cleanExe, ['-m', 'pip', 'install', '--user', '--disable-pip-version-check', pkg, if (mirror.isNotEmpty) ...['-i', mirror]]);
          if (retry.exitCode == 0) {
            ok = true;
            break;
          }
          lastErr = '${retry.stderr}\n${retry.stdout}'.trim().split('\n').last.trim();
        }
      }
      if (ok) {
        installed.add(pkg);
      } else {
        failed[pkg] = lastErr;
      }
    }

    final refreshed = onRefreshProbe != null ? await onRefreshProbe() : null;
    final allOk = failed.isEmpty;
    final msg = allOk
        ? 'Python 依赖已安装完成 (${installed.join(", ")})'
        : (installed.isNotEmpty
            ? '部分依赖已安装 (${installed.join(", ")})；失败: ${failed.keys.join(", ")}'
            : 'pip 安装失败: ${failed.entries.map((e) => "${e.key}(${e.value})").join("; ")}');
    return {
      'ok': allOk,
      'partial': !allOk && installed.isNotEmpty,
      'runtimeId': 'python',
      'installed': installed,
      'failed': failed,
      if (refreshed != null) 'item': refreshed,
      'message': msg,
    };
  }
}
