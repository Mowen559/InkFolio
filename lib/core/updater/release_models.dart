import 'dart:io';
import 'package:flutter/foundation.dart';

/// 发版安装包目标平台分类
enum ReleasePlatform {
  windows('Windows', 'PC 桌面端'),
  macos('macOS', 'Mac 桌面端'),
  ios('iOS', 'iPhone / iPad'),
  android('Android', '安卓 / 电视'),
  harmonyos('HarmonyOS', '鸿蒙端'),
  other('其他平台', '通用包');

  final String label;
  final String subtitle;
  const ReleasePlatform(this.label, this.subtitle);
}

/// 单个 GitHub Release 安装包资产模型
class ReleaseAsset {
  final String name;
  final String downloadUrl;
  final int sizeBytes;
  final ReleasePlatform platform;
  final String? archHint;

  const ReleaseAsset({
    required this.name,
    required this.downloadUrl,
    required this.sizeBytes,
    required this.platform,
    this.archHint,
  });

  String get formattedSize => formatBytes(sizeBytes);

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '未知大小';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  /// 根据资产文件名精确识别所属平台
  static ReleasePlatform classifyPlatform(String fileName) {
    final lower = fileName.trim().toLowerCase();
    if (lower.endsWith('.hap') ||
        lower.endsWith('.app') ||
        lower.contains('harmony') ||
        lower.contains('ohos')) {
      return ReleasePlatform.harmonyos;
    }
    if (lower.endsWith('.apk') || lower.contains('android')) {
      return ReleasePlatform.android;
    }
    if (lower.endsWith('.ipa') || RegExp(r'(^|[-_.])ios([-_.]|$)').hasMatch(lower)) {
      return ReleasePlatform.ios;
    }
    if (lower.endsWith('.dmg') ||
        lower.endsWith('.pkg') ||
        lower.contains('macos') ||
        lower.contains('darwin') ||
        RegExp(r'(^|[-_.])mac(os)?([-_.]|$)').hasMatch(lower)) {
      return ReleasePlatform.macos;
    }
    if (lower.endsWith('.exe') ||
        lower.endsWith('.msix') ||
        lower.endsWith('.msi') ||
        lower.contains('windows') ||
        RegExp(r'(^|[-_.])win(32|64)?([-_.]|$)').hasMatch(lower)) {
      return ReleasePlatform.windows;
    }
    return ReleasePlatform.other;
  }

  /// 从文件名提取架构提示（arm64 / x64 / universal 等）
  static String? extractArchHint(String fileName) {
    final lower = fileName.toLowerCase();
    if (lower.contains('arm64-v8a') || lower.contains('arm64') || lower.contains('aarch64')) {
      return 'arm64';
    }
    if (lower.contains('armeabi-v7a') || lower.contains('armv7')) return 'armv7';
    if (lower.contains('x86_64') || lower.contains('x64') || lower.contains('amd64')) return 'x64';
    if (lower.contains('universal')) return 'universal';
    return null;
  }

  factory ReleaseAsset.fromGitHubJson(Map<String, dynamic> json) {
    final name = (json['name'] ?? '').toString();
    return ReleaseAsset(
      name: name,
      downloadUrl: (json['browser_download_url'] ?? '').toString(),
      sizeBytes: (json['size'] as num?)?.toInt() ?? 0,
      platform: classifyPlatform(name),
      archHint: extractArchHint(name),
    );
  }
}

/// GitHub Release 发版信息聚合模型
class AppReleaseInfo {
  final String tagName;
  final String version;
  final String title;
  final String releaseNotes;
  final String publishedAt;
  final String htmlUrl;
  final List<ReleaseAsset> assets;

  const AppReleaseInfo({
    required this.tagName,
    required this.version,
    required this.title,
    required this.releaseNotes,
    required this.publishedAt,
    required this.htmlUrl,
    required this.assets,
  });

  /// 选择当前设备最匹配的安装包资产
  ReleaseAsset? selectBestAsset(ReleasePlatform target, {String? preferredArch}) {
    final candidates = assets.where((a) => a.platform == target).toList();
    if (candidates.isEmpty) return null;
    if (preferredArch != null && preferredArch.isNotEmpty) {
      final normArch = preferredArch.toLowerCase();
      for (final item in candidates) {
        final hint = item.archHint?.toLowerCase();
        if (hint != null && (normArch.contains(hint) || hint.contains(normArch))) {
          return item;
        }
      }
    }
    // Windows 优先安装包 (.exe / .msix) 再选绿色包 (.zip)；macOS 优先 .dmg
    if (target == ReleasePlatform.windows) {
      for (final ext in ['.exe', '.msix', '.zip']) {
        final found = candidates.where((a) => a.name.toLowerCase().endsWith(ext));
        if (found.isNotEmpty) return found.first;
      }
    } else if (target == ReleasePlatform.macos) {
      for (final ext in ['.dmg', '.pkg', '.zip']) {
        final found = candidates.where((a) => a.name.toLowerCase().endsWith(ext));
        if (found.isNotEmpty) return found.first;
      }
    }
    return candidates.first;
  }

  @visibleForTesting
  static ReleasePlatform? debugPlatformOverride;

  /// 检测当前运行平台
  static ReleasePlatform detectCurrentPlatform() {
    if (debugPlatformOverride != null) return debugPlatformOverride!;
    if (kIsWeb) return ReleasePlatform.other;
    if (Platform.isWindows) return ReleasePlatform.windows;
    if (Platform.isMacOS) return ReleasePlatform.macos;
    if (Platform.isIOS) return ReleasePlatform.ios;
    if (Platform.isAndroid) return ReleasePlatform.android;
    return ReleasePlatform.other;
  }
}

/// 语义化版本解析与比对工具（兼容 v1.0.6+12 构建号）
class SemverComparator {
  SemverComparator._();

  static ({int major, int minor, int patch, int build, String pre})? parse(String raw) {
    final cleaned = raw.trim().replaceFirst(RegExp(r'^v', caseSensitive: false), '');
    final m = RegExp(r'^(\d+)(?:\.(\d+))?(?:\.(\d+))?(?:\+(\d+))?(?:-(.+))?$').firstMatch(cleaned);
    if (m == null) return null;
    return (
      major: int.parse(m.group(1)!),
      minor: int.tryParse(m.group(2) ?? '0') ?? 0,
      patch: int.tryParse(m.group(3) ?? '0') ?? 0,
      build: int.tryParse(m.group(4) ?? '0') ?? 0,
      pre: (m.group(5) ?? '').trim(),
    );
  }

  /// 返回 1 表示 remote > local，0 表示相等，-1 表示 remote < local
  static int compare(String remote, String local) {
    final r = parse(remote);
    final l = parse(local);
    if (r == null || l == null) return remote.compareTo(local).sign;
    for (final pair in [
      (r.major, l.major),
      (r.minor, l.minor),
      (r.patch, l.patch),
    ]) {
      if (pair.$1 != pair.$2) return pair.$1 > pair.$2 ? 1 : -1;
    }
    if (r.pre.isEmpty && l.pre.isNotEmpty) return 1;
    if (r.pre.isNotEmpty && l.pre.isEmpty) return -1;
    if (r.build > 0 && l.build > 0 && r.build != l.build) {
      return r.build > l.build ? 1 : -1;
    }
    return 0;
  }
}

/// 流式下载进度快照
class DownloadProgress {
  final int receivedBytes;
  final int totalBytes;
  final double bytesPerSecond;

  const DownloadProgress({
    required this.receivedBytes,
    required this.totalBytes,
    required this.bytesPerSecond,
  });

  double? get fraction => totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : null;

  String get formattedSpeed {
    if (bytesPerSecond <= 0) return '连接中...';
    if (bytesPerSecond < 1024) return '${bytesPerSecond.toStringAsFixed(0)} B/s';
    if (bytesPerSecond < 1024 * 1024) return '${(bytesPerSecond / 1024).toStringAsFixed(1)} KB/s';
    return '${(bytesPerSecond / (1024 * 1024)).toStringAsFixed(2)} MB/s';
  }
}
