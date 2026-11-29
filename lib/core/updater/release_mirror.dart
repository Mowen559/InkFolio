import 'package:dio/dio.dart';

/// GitHub 下载加速镜像预设节点
class ReleaseMirrorPreset {
  final String id;
  final String name;
  final String prefix;
  final String description;
  final bool isRecommended;

  const ReleaseMirrorPreset({
    required this.id,
    required this.name,
    required this.prefix,
    required this.description,
    this.isRecommended = false,
  });
}

/// 镜像节点连通性与延迟测速结果
class MirrorProbeResult {
  final ReleaseMirrorPreset preset;
  final bool ok;
  final int latencyMs;
  final String? error;

  const MirrorProbeResult({
    required this.preset,
    required this.ok,
    required this.latencyMs,
    this.error,
  });
}

/// GitHub Releases 与 Raw 资产下载镜像加速引擎
class ReleaseMirror {
  ReleaseMirror._();

  static const String defaultMirrorPrefix = 'https://ghfast.top/';

  static const List<ReleaseMirrorPreset> presets = [
    ReleaseMirrorPreset(
      id: 'ghfast',
      name: 'GHFast 极速镜像',
      prefix: 'https://ghfast.top/',
      description: '多 CDN 节点加速分发，国内下载 Release 安装包优先推荐',
      isRecommended: true,
    ),
    ReleaseMirrorPreset(
      id: 'ghproxy',
      name: 'GHProxy 经典镜像',
      prefix: 'https://ghproxy.net/',
      description: '老牌稳定开源反代节点，适合跨平台安装包高速拉取',
    ),
    ReleaseMirrorPreset(
      id: 'gitmirror',
      name: 'GitMirror 加速',
      prefix: 'https://hub.gitmirror.com/',
      description: '多线 BGP 缓存加速节点，适合持续稳定下载',
    ),
    ReleaseMirrorPreset(
      id: 'ghps',
      name: 'GHPS 公益通道',
      prefix: 'https://ghps.cc/',
      description: '轻量级备用加速节点，适合主节点繁忙时自动兜底',
    ),
    ReleaseMirrorPreset(
      id: 'direct',
      name: '官方直连 (不加速)',
      prefix: '',
      description: '直连 GitHub 官方节点，适合已配置全局代理或海外网络',
    ),
  ];

  static final RegExp _githubUrlPattern = RegExp(
    r'(https?:\/\/(?:[\w-]+\.)?github\.com\/[^\s"<>]+|https?:\/\/raw\.githubusercontent\.com\/[^\s"<>]+|https?:\/\/(?:objects|github-releases)\.githubusercontent\.com\/[^\s"<>]+)',
    caseSensitive: false,
  );

  /// 规范化镜像前缀（保留空串表示直连；非空确保包含协议头与末尾斜杠）
  static String normalizePrefix(String? prefix) {
    if (prefix == null) return '';
    var p = prefix.trim();
    if (p.isEmpty) return '';
    if (!RegExp(r'^https?:\/\/', caseSensitive: false).hasMatch(p)) {
      p = 'https://$p';
    }
    if (!p.endsWith('/')) {
      p = '$p/';
    }
    return p;
  }

  /// 从可能已被镜像包裹的 URL 中提取原始 GitHub 地址
  static String? extractOriginalGitHubUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return null;
    return _githubUrlPattern.firstMatch(trimmed)?.group(1);
  }

  /// 判断链接是否属于 GitHub 资源地址
  static bool isGitHubUrl(String url) => extractOriginalGitHubUrl(url) != null;

  /// 将原始或已包装 GitHub 地址幂等地转换为目标加速地址
  static String applyMirror(String originalUrl, String? mirrorPrefix) {
    final trimmed = originalUrl.trim();
    if (trimmed.isEmpty) return trimmed;
    final rawGitHub = extractOriginalGitHubUrl(trimmed);
    if (rawGitHub == null) return trimmed;
    final normalized = normalizePrefix(mirrorPrefix);
    if (normalized.isEmpty) return rawGitHub;
    return '$normalized$rawGitHub';
  }

  /// 按优先级生成去重后的可用加速前缀候选列表
  static List<String> candidatePrefixes([String? preferred]) {
    final out = <String>[];
    void addIfNonEmpty(String? raw) {
      final norm = normalizePrefix(raw);
      if (norm.isNotEmpty && !out.contains(norm)) out.add(norm);
    }

    addIfNonEmpty(preferred);
    addIfNonEmpty(defaultMirrorPrefix);
    for (final p in presets) {
      addIfNonEmpty(p.prefix);
    }
    return out;
  }

  /// 根据前缀查找预设名称，自定义节点返回「自定义镜像」
  static String describePrefix(String? prefix) {
    final norm = normalizePrefix(prefix);
    for (final p in presets) {
      if (normalizePrefix(p.prefix) == norm) return p.name;
    }
    return norm.isEmpty ? '官方直连' : '自定义镜像 ($norm)';
  }

  /// 探测单个镜像节点的可用性与延迟
  static Future<MirrorProbeResult> probeMirror(
    Dio dio,
    ReleaseMirrorPreset preset, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final norm = normalizePrefix(preset.prefix);
    final probeUrl = norm.isEmpty
        ? 'https://github.com/Mowen559/seacloud/releases/latest'
        : '${norm}https://github.com/Mowen559/seacloud/releases/latest';
    final sw = Stopwatch()..start();
    try {
      final res = await dio.head<void>(
        probeUrl,
        options: Options(
          sendTimeout: timeout,
          receiveTimeout: timeout,
          followRedirects: true,
          validateStatus: (code) => code != null && code < 500,
        ),
      );
      sw.stop();
      final status = res.statusCode ?? 0;
      final ok = status >= 200 && status < 400;
      return MirrorProbeResult(
        preset: preset,
        ok: ok,
        latencyMs: sw.elapsedMilliseconds,
        error: ok ? null : 'HTTP $status',
      );
    } catch (e) {
      sw.stop();
      return MirrorProbeResult(
        preset: preset,
        ok: false,
        latencyMs: sw.elapsedMilliseconds,
        error: '连接超时或不可达',
      );
    }
  }

  /// 并发测速全部镜像节点并按「可用优先 + 延迟升序」排序
  static Future<List<MirrorProbeResult>> probeAll(
    Dio dio, {
    List<ReleaseMirrorPreset> extraPresets = const [],
  }) async {
    final all = [...presets, ...extraPresets];
    final results = await Future.wait(all.map((p) => probeMirror(dio, p)));
    results.sort((a, b) {
      if (a.ok != b.ok) return a.ok ? -1 : 1;
      return a.latencyMs.compareTo(b.latencyMs);
    });
    return results;
  }
}
