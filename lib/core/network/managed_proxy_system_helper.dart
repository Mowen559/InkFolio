import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// 桌面端系统代理快照（用于可选开启系统代理并在停止/异常退出时无损回滚）
class SystemProxySnapshot {
  final int proxyEnable;
  final String proxyServer;
  final String proxyOverride;

  const SystemProxySnapshot({
    required this.proxyEnable,
    required this.proxyServer,
    required this.proxyOverride,
  });

  Map<String, dynamic> toJson() => {
        'proxyEnable': proxyEnable,
        'proxyServer': proxyServer,
        'proxyOverride': proxyOverride,
      };

  factory SystemProxySnapshot.fromJson(Map<String, dynamic> json) => SystemProxySnapshot(
        proxyEnable: int.tryParse('${json['proxyEnable'] ?? 0}') ?? 0,
        proxyServer: '${json['proxyServer'] ?? ''}'.trim(),
        proxyOverride: '${json['proxyOverride'] ?? ''}'.trim(),
      );
}

/// 受管代理内核纯函数辅助：YAML 环回安全清洗、二进制解包校验、REST 路径白名单与系统代理快照
class ManagedProxySystemHelper {
  ManagedProxySystemHelper._();

  static const Set<String> _strippedTopLevelKeys = {
    'port',
    'socks-port',
    'mixed-port',
    'redir-port',
    'tproxy-port',
    'allow-lan',
    'bind-address',
    'external-controller',
    'external-controller-tls',
    'external-controller-unix',
    'external-controller-pipe',
    'external-ui',
    'secret',
    'mode',
    'tun',
  };

  static const Set<String> allowedModes = {'rule', 'global', 'direct'};
  static const Set<String> allowedControllerMethods = {'GET', 'PUT', 'POST', 'PATCH', 'DELETE'};
  static const List<String> _allowedControllerPrefixes = [
    '/version',
    '/configs',
    '/proxies',
    '/rules',
    '/connections',
    '/providers/proxies',
    '/providers/rules',
    '/group',
    '/cache/fakeip/flush',
  ];

  /// 校验控制器路径是否严格属于本机 Mihomo REST API 白名单（阻断穿越与任意域名，允许 delay 查询参数带目标 URL）
  static bool isAllowedControllerPath(String rawPath) {
    final trimmed = rawPath.trim();
    if (trimmed.isEmpty || !trimmed.startsWith('/') || trimmed.startsWith('//')) return false;
    if (trimmed.contains('\r') || trimmed.contains('\n')) return false;
    final pathOnly = trimmed.split('?').first;
    if (pathOnly.contains('://') || pathOnly.contains('..') || pathOnly.contains('\\')) {
      return false;
    }
    return _allowedControllerPrefixes.any(
      (prefix) => pathOnly == prefix || pathOnly.startsWith('$prefix/'),
    );
  }

  /// 强制覆盖危险/冲突顶层键，保证受管内核仅监听 127.0.0.1 环回并启用随机 Bearer Secret
  static String prepareManagedClashYaml({
    required String rawYaml,
    required int mixedPort,
    required int controllerPort,
    required String secret,
    String mode = 'rule',
  }) {
    final safeMode = allowedModes.contains(mode.trim().toLowerCase()) ? mode.trim().toLowerCase() : 'rule';
    final lines = const LineSplitter().convert(rawYaml);
    final kept = <String>[];
    bool skippingBlock = false;

    for (final line in lines) {
      final isIndented = line.startsWith(' ') || line.startsWith('\t');
      final trimmed = line.trim();
      if (skippingBlock) {
        if (trimmed.isEmpty || isIndented || trimmed.startsWith('#')) {
          continue;
        }
        skippingBlock = false;
      }
      if (!isIndented && trimmed.isNotEmpty && !trimmed.startsWith('#')) {
        final colonIdx = trimmed.indexOf(':');
        if (colonIdx > 0) {
          final key = trimmed.substring(0, colonIdx).trim().toLowerCase();
          if (_strippedTopLevelKeys.contains(key)) {
            skippingBlock = true;
            continue;
          }
        }
      }
      kept.add(line);
    }

    final header = [
      '# Managed by DeepCloud ManagedProxyRuntimeService (loopback-only)',
      'mixed-port: $mixedPort',
      'allow-lan: false',
      'bind-address: "127.0.0.1"',
      'mode: $safeMode',
      'log-level: info',
      'external-controller: "127.0.0.1:$controllerPort"',
      'secret: "$secret"',
      'ipv6: false',
      'unified-delay: true',
      'tcp-concurrent: true',
      'find-process-mode: off',
      '',
    ].join('\n');

    final body = kept.join('\n').trim();
    if (body.isEmpty) {
      return '$header\nproxies: []\nproxy-groups:\n  - name: "PROXY"\n    type: select\n    proxies:\n      - DIRECT\nrules:\n  - MATCH,DIRECT\n';
    }
    return '$header\n$body\n';
  }

  /// 从本地文件（裸可执行文件 / `.zip` / `.gz`）提取 mihomo 可执行文件并可选校验 SHA-256
  static Future<({File binary, String sha256Hex})> installBinaryFromFile({
    required File sourceFile,
    required Directory targetDir,
    String? expectedSha256,
  }) async {
    if (!await sourceFile.exists()) {
      throw FileSystemException('未找到内核文件', sourceFile.path);
    }
    final rawBytes = await sourceFile.readAsBytes();
    if (rawBytes.isEmpty) throw const FormatException('内核文件为空');

    final actualRawSha = sha256.convert(rawBytes).toString().toLowerCase();
    final wantSha = (expectedSha256 ?? '').trim().toLowerCase();
    if (wantSha.isNotEmpty && actualRawSha != wantSha) {
      throw FormatException('SHA-256 校验失败（期望 $wantSha，实际 $actualRawSha）');
    }

    await targetDir.create(recursive: true);
    final ext = p.extension(sourceFile.path).toLowerCase();
    List<int> binaryBytes;

    if (ext == '.zip') {
      final archive = ZipDecoder().decodeBytes(rawBytes);
      ArchiveFile? picked;
      for (final f in archive.files) {
        if (!f.isFile) continue;
        final name = p.basename(f.name).toLowerCase();
        if (Platform.isWindows && name.endsWith('.exe')) {
          picked = f;
          break;
        }
        if (!Platform.isWindows && (name.contains('mihomo') || name.contains('clash')) && !name.endsWith('.txt') && !name.endsWith('.md')) {
          picked = f;
          break;
        }
      }
      if (picked == null) throw const FormatException('ZIP 压缩包中未找到 mihomo 可执行文件');
      binaryBytes = picked.content as List<int>;
    } else if (ext == '.gz') {
      binaryBytes = GZipDecoder().decodeBytes(rawBytes);
    } else {
      binaryBytes = rawBytes;
    }

    final destName = Platform.isWindows ? 'mihomo.exe' : 'mihomo';
    final destFile = File(p.join(targetDir.path, destName));
    await destFile.writeAsBytes(binaryBytes, flush: true);
    if (!Platform.isWindows) {
      try {
        await Process.run('chmod', ['+x', destFile.path]);
      } catch (_) {}
    }
    final binSha = sha256.convert(binaryBytes).toString().toLowerCase();
    return (binary: destFile, sha256Hex: binSha);
  }

  /// Windows 系统代理快照与切换（仅在用户显式勾选「设为系统代理」时调用）
  static Future<SystemProxySnapshot?> captureWindowsSystemProxy() async {
    if (!Platform.isWindows) return null;
    try {
      final res = await Process.run('reg', [
        'query',
        r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings',
      ]);
      if (res.exitCode != 0) return null;
      final out = res.stdout.toString();
      final enableMatch = RegExp(r'ProxyEnable\s+REG_DWORD\s+0x([0-9a-fA-F]+)').firstMatch(out);
      final serverMatch = RegExp(r'ProxyServer\s+REG_SZ\s+([^\r\n]+)').firstMatch(out);
      final bypassMatch = RegExp(r'ProxyOverride\s+REG_SZ\s+([^\r\n]+)').firstMatch(out);
      return SystemProxySnapshot(
        proxyEnable: int.tryParse(enableMatch?.group(1) ?? '0', radix: 16) ?? 0,
        proxyServer: (serverMatch?.group(1) ?? '').trim(),
        proxyOverride: (bypassMatch?.group(1) ?? '').trim(),
      );
    } catch (_) {
      return null;
    }
  }

  static Future<bool> applyWindowsSystemProxy({
    required bool enable,
    int? port,
    SystemProxySnapshot? restoreSnapshot,
  }) async {
    if (!Platform.isWindows) return false;
    const regKey = r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings';
    try {
      if (enable && port != null && port > 0) {
        await Process.run('reg', ['add', regKey, '/v', 'ProxyEnable', '/t', 'REG_DWORD', '/d', '1', '/f']);
        await Process.run('reg', ['add', regKey, '/v', 'ProxyServer', '/t', 'REG_SZ', '/d', '127.0.0.1:$port', '/f']);
        await Process.run('reg', [
          'add', regKey, '/v', 'ProxyOverride', '/t', 'REG_SZ',
          '/d', 'localhost;127.*;10.*;172.16.*;192.168.*;<local>', '/f',
        ]);
        await notifyWindowsSystemProxyChanged();
        return true;
      }
      final snap = restoreSnapshot;
      if (snap != null) {
        await Process.run('reg', ['add', regKey, '/v', 'ProxyEnable', '/t', 'REG_DWORD', '/d', '${snap.proxyEnable}', '/f']);
        if (snap.proxyServer.isNotEmpty) {
          await Process.run('reg', ['add', regKey, '/v', 'ProxyServer', '/t', 'REG_SZ', '/d', snap.proxyServer, '/f']);
        }
        if (snap.proxyOverride.isNotEmpty) {
          await Process.run('reg', ['add', regKey, '/v', 'ProxyOverride', '/t', 'REG_SZ', '/d', snap.proxyOverride, '/f']);
        }
      } else {
        await Process.run('reg', ['add', regKey, '/v', 'ProxyEnable', '/t', 'REG_DWORD', '/d', '0', '/f']);
      }
      await notifyWindowsSystemProxyChanged();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 调用 Win32 `wininet.dll!InternetSetOption` 立即广播系统代理变更，避免浏览器缓存旧代理
  static Future<void> notifyWindowsSystemProxyChanged() async {
    if (!Platform.isWindows) return;
    try {
      const psScript = r'''
$sig = '[DllImport("wininet.dll", SetLastError=true)] public static extern bool InternetSetOption(IntPtr hInternet, int dwOption, IntPtr lpBuffer, int dwBufferLength);'
$w = Add-Type -MemberDefinition $sig -Name 'WinInetRefresh' -Namespace 'DeepCloudNet' -PassThru
$w::InternetSetOption([IntPtr]::Zero, 39, [IntPtr]::Zero, 0) | Out-Null
$w::InternetSetOption([IntPtr]::Zero, 37, [IntPtr]::Zero, 0) | Out-Null
''';
      await Process.run('powershell', [
        '-NoProfile', '-NonInteractive', '-Command', psScript,
      ]).timeout(const Duration(seconds: 4));
    } catch (_) {}
  }

  /// 从 GitHub Releases JSON 匹配当前 OS/架构的官方内核下载地址（优先遵循插件 `runtime-manifest.json` 声明）
  static String selectMihomoReleaseAssetUrl(
    dynamic releaseJson, {
    Map<String, dynamic>? manifest,
  }) {
    if (releaseJson is! Map || releaseJson['assets'] is! List) {
      throw const FormatException('无法解析代理内核最新发布清单');
    }
    final arch = Platform.version.toLowerCase().contains('arm64') ? 'arm64' : 'amd64';
    final osKey = Platform.isWindows ? 'windows' : (Platform.isMacOS ? 'macos' : 'linux');
    final osTag = Platform.isWindows ? 'windows' : (Platform.isMacOS ? 'darwin' : 'linux');
    final wantExt = Platform.isWindows ? '.zip' : '.gz';

    RegExp? patternRe;
    final platforms = manifest?['platforms'];
    if (platforms is Map && platforms[osKey] is Map) {
      final rawPat = '${(platforms[osKey] as Map)['assetPattern'] ?? ''}'.trim().toLowerCase();
      if (rawPat.isNotEmpty) {
        final expanded = rawPat.replaceAll('{arch}', arch);
        final escaped = RegExp.escape(expanded).replaceAll(r'\*', '.*');
        patternRe = RegExp('^$escaped\$');
      }
    }

    String? fallback;
    for (final rawAsset in releaseJson['assets'] as List) {
      if (rawAsset is! Map) continue;
      final name = '${rawAsset['name'] ?? ''}'.toLowerCase();
      final url = '${rawAsset['browser_download_url'] ?? ''}'.trim();
      if (url.isEmpty) continue;
      final matched = patternRe != null
          ? patternRe.hasMatch(name)
          : (name.endsWith(wantExt) && name.contains('mihomo-$osTag-$arch'));
      if (!matched) continue;
      if (!name.contains('compatible') && !name.contains('go120')) return url;
      fallback ??= url;
    }
    if (fallback != null) return fallback;
    throw FormatException('未在官方发布中找到匹配 $osTag-$arch 的内核包');
  }

  /// 探测 mihomo 二进制版本输出
  static Future<String?> probeBinaryVersion(File bin) async {
    try {
      final res = await Process.run(bin.path, ['-v']).timeout(const Duration(seconds: 3));
      final out = '${res.stdout} ${res.stderr}'.trim();
      return out.isEmpty ? null : out.split('\n').first.trim();
    } catch (_) {
      return null;
    }
  }

  /// 分配一个当前空闲的 127.0.0.1 环回端口
  static Future<int> allocateFreeLoopbackPort() async {
    final sock = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = sock.port;
    await sock.close();
    return port;
  }

  /// 脱敏日志中的随机 Secret 与敏感订阅 Token
  static String redactLogLine(String raw, String secret) {
    var clean = raw.trimRight();
    if (secret.isNotEmpty) clean = clean.replaceAll(secret, '[REDACTED]');
    clean = clean.replaceAll(RegExp(r'(?:token|secret|password|key)=[^&\s"]+', caseSensitive: false), '[REDACTED]');
    return clean;
  }

  /// 受控转发至本机环回 Mihomo REST 控制器（严格路径白名单 + 宿主内部注入 Bearer Secret）
  static Future<Map<String, dynamic>> forwardControllerRequest({
    required int controllerPort,
    required String secret,
    required String method,
    required String path,
    dynamic body,
  }) async {
    final upper = method.trim().toUpperCase();
    if (!allowedControllerMethods.contains(upper)) {
      return {'ok': false, 'message': '不支持的控制器方法: $upper'};
    }
    if (!isAllowedControllerPath(path)) {
      return {'ok': false, 'message': '控制器路径不在安全白名单内: $path'};
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final uri = Uri.parse('http://127.0.0.1:$controllerPort$path');
      final req = await client.openUrl(upper, uri).timeout(const Duration(seconds: 8));
      req.headers.set('Authorization', 'Bearer $secret');
      req.headers.set('Accept', 'application/json');
      if (body != null && upper != 'GET') {
        req.headers.set('Content-Type', 'application/json; charset=utf-8');
        req.add(utf8.encode(body is String ? body : jsonEncode(body)));
      }
      final resp = await req.close().timeout(const Duration(seconds: 10));
      final rawText = await resp.transform(utf8.decoder).join();
      dynamic parsed = rawText;
      if (rawText.trim().startsWith('{') || rawText.trim().startsWith('[')) {
        try { parsed = jsonDecode(rawText); } catch (_) {}
      }
      final ok = resp.statusCode >= 200 && resp.statusCode < 300;
      return {
        'ok': ok,
        'statusCode': resp.statusCode,
        'data': parsed,
        if (!ok) 'message': rawText.isNotEmpty ? rawText : 'HTTP ${resp.statusCode}',
      };
    } catch (e) {
      return {'ok': false, 'message': '控制器调用失败: $e'};
    } finally {
      client.close(force: true);
    }
  }
}
