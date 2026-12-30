import 'package:path/path.dart' as p;

/// 宿主当前对外提供的插件契约版本（仅在破坏性变更时递增，兼容旧版区间）
const int kMohaiHostApiVersion = 2;

/// 跨端支持的平台标识
const Set<String> kKnownPluginPlatforms = {
  'android',
  'ios',
  'windows',
  'macos',
  'linux',
  'electron',
  'web',
};

/// 纯字体资源包允许的扩展名
const Set<String> kAllowedFontExtensions = {'.ttf', '.otf', '.ttc'};

/// 插件兼容性声明（`compatibility`）
class WebBundleCompatibility {
  final int hostApiMin;
  final int hostApiMax;
  final List<String> requiredNamespaces;
  final List<String> platforms;

  const WebBundleCompatibility({
    this.hostApiMin = 1,
    this.hostApiMax = kMohaiHostApiVersion,
    this.requiredNamespaces = const [],
    this.platforms = const [],
  });

  factory WebBundleCompatibility.fromJson(dynamic raw) {
    if (raw is! Map) return const WebBundleCompatibility();
    final map = Map<String, dynamic>.from(raw);
    final minVer = int.tryParse('${map['hostApiMin'] ?? 1}') ?? 1;
    final maxVer = int.tryParse('${map['hostApiMax'] ?? kMohaiHostApiVersion}') ?? kMohaiHostApiVersion;
    final namespaces = (map['requiredNamespaces'] is List)
        ? (map['requiredNamespaces'] as List).map((e) => '$e'.trim()).where((e) => e.isNotEmpty).toList()
        : const <String>[];
    final plats = (map['platforms'] is List)
        ? (map['platforms'] as List).map((e) => '$e'.trim().toLowerCase()).where((e) => e.isNotEmpty).toList()
        : const <String>[];
    return WebBundleCompatibility(
      hostApiMin: minVer,
      hostApiMax: maxVer,
      requiredNamespaces: namespaces,
      platforms: plats,
    );
  }

  Map<String, dynamic> toJson() => {
        'hostApiMin': hostApiMin,
        'hostApiMax': hostApiMax,
        if (requiredNamespaces.isNotEmpty) 'requiredNamespaces': requiredNamespaces,
        if (platforms.isNotEmpty) 'platforms': platforms,
      };

  /// 校验当前宿主版本、平台与已注册命名空间是否满足插件要求
  List<String> validateAgainstHost({
    int hostApiVersion = kMohaiHostApiVersion,
    String? currentPlatform,
    Iterable<String> availableNamespaces = const [],
  }) {
    final errors = <String>[];
    if (hostApiMin < 1 || hostApiMax < hostApiMin) {
      errors.add('compatibility 版本区间非法: [$hostApiMin, $hostApiMax]');
      return errors;
    }
    if (hostApiVersion < hostApiMin || hostApiVersion > hostApiMax) {
      errors.add(
        '插件契约版本不兼容：插件要求 hostApi $hostApiMin..$hostApiMax，当前宿主为 $hostApiVersion',
      );
    }
    if (platforms.isNotEmpty && currentPlatform != null && currentPlatform.trim().isNotEmpty) {
      final norm = currentPlatform.trim().toLowerCase();
      if (!platforms.contains(norm)) {
        errors.add('插件未声明支持当前平台 "$norm"（支持: ${platforms.join(', ')}）');
      }
    }
    if (requiredNamespaces.isNotEmpty) {
      final nsSet = availableNamespaces.map((e) => e.trim()).toSet();
      for (final ns in requiredNamespaces) {
        if (!nsSet.contains(ns)) {
          errors.add('缺少插件依赖的宿主命名空间: $ns');
        }
      }
    }
    return errors;
  }
}

/// 纯字体包（`kind: "font"`）单个字体家族声明
class WebBundleFontFace {
  final String id;
  final String? label;
  final String regular;
  final String? medium;
  final String? bold;

  const WebBundleFontFace({
    required this.id,
    this.label,
    required this.regular,
    this.medium,
    this.bold,
  });

  List<String> get assetPaths => [
        regular,
        if (medium != null && medium!.trim().isNotEmpty) medium!,
        if (bold != null && bold!.trim().isNotEmpty) bold!,
      ];

  Map<String, dynamic> toJson() => {
        'id': id,
        if (label != null && label!.trim().isNotEmpty) 'label': label,
        'regular': regular,
        if (medium != null && medium!.trim().isNotEmpty) 'medium': medium,
        if (bold != null && bold!.trim().isNotEmpty) 'bold': bold,
      };
}

/// 纯字体包与文件 SHA-256 清单解析辅助
class WebBundleFontManifestHelper {
  WebBundleFontManifestHelper._();

  static final RegExp _fontIdRe = RegExp(r'^[a-zA-Z0-9._-]{1,80}$');
  static final RegExp _sha256Re = RegExp(r'^[0-9a-f]{64}$');

  static bool isValidFontAssetPath(String raw) {
    final norm = raw.replaceAll('\\', '/').trim();
    if (!norm.startsWith('assets/')) return false;
    final ext = p.extension(norm).toLowerCase();
    return kAllowedFontExtensions.contains(ext);
  }

  /// 纯字体包内只允许 `mohai-slot.json`、`assets/*.ttf|otf|ttc` 与 `licenses/*`
  static String? validateFontBundleEntry(String rawPath, String manifestFileName) {
    final norm = rawPath.replaceAll('\\', '/').trim();
    if (norm == manifestFileName) return null;
    if (norm.startsWith('licenses/')) return null;
    if (isValidFontAssetPath(norm)) return null;
    return '纯字体包仅允许 assets/*.{ttf,otf,ttc} 与 licenses/*，发现非法文件: $rawPath';
  }

  static ({List<WebBundleFontFace> fonts, List<String> errors}) parseFonts(
    dynamic rawFonts, {
    required bool required,
    Map<String, String>? fileInventory,
    required String? Function(String path) validateRelativePath,
  }) {
    final errors = <String>[];
    if (rawFonts is! List || rawFonts.isEmpty) {
      if (required) errors.add('纯字体包 (kind: "font") 必须声明至少 1 项 fonts');
      return (fonts: const [], errors: errors);
    }

    final seen = <String>{};
    final out = <WebBundleFontFace>[];
    for (final item in rawFonts) {
      if (item is! Map) {
        errors.add('fonts 数组元素必须为对象');
        continue;
      }
      final map = Map<String, dynamic>.from(item);
      final id = '${map['id'] ?? ''}'.trim();
      final label = map['label']?.toString().trim();
      final regular = '${map['regular'] ?? ''}'.replaceAll('\\', '/').trim();
      final medium = map['medium']?.toString().replaceAll('\\', '/').trim();
      final bold = map['bold']?.toString().replaceAll('\\', '/').trim();

      if (!_fontIdRe.hasMatch(id)) {
        errors.add('字体 id 非法: "$id"');
        continue;
      }
      if (!seen.add(id)) {
        errors.add('字体 id 重复: "$id"');
        continue;
      }
      final checkPaths = <String>[
        regular,
        if (medium != null && medium.isNotEmpty) medium,
        if (bold != null && bold.isNotEmpty) bold,
      ];
      if (regular.isEmpty) {
        errors.add('字体 "$id" 缺少 regular 字体文件路径');
        continue;
      }
      var hasErr = false;
      for (final path in checkPaths) {
        final pathErr = validateRelativePath(path);
        if (pathErr != null) {
          errors.add('字体 "$id" 路径无效: $pathErr');
          hasErr = true;
        } else if (!isValidFontAssetPath(path)) {
          errors.add('字体 "$id" 文件必须位于 assets/ 且后缀为 .ttf/.otf/.ttc: $path');
          hasErr = true;
        } else if (fileInventory != null && fileInventory.isNotEmpty && !fileInventory.containsKey(path)) {
          errors.add('字体 "$id" 引用文件未在 files 清单中登记: $path');
          hasErr = true;
        }
      }
      if (!hasErr) {
        out.add(WebBundleFontFace(
          id: id,
          label: (label != null && label.isNotEmpty) ? label : id,
          regular: regular,
          medium: (medium != null && medium.isNotEmpty) ? medium : null,
          bold: (bold != null && bold.isNotEmpty) ? bold : null,
        ));
      }
    }
    return (fonts: out, errors: errors);
  }

  static ({Map<String, String> files, List<String> errors}) parseFileInventory(
    dynamic rawFiles,
    String manifestFileName, {
    required String? Function(String path) validateRelativePath,
  }) {
    final errors = <String>[];
    final files = <String, String>{};
    if (rawFiles == null) return (files: files, errors: errors);
    if (rawFiles is! Map) {
      return (files: files, errors: ['files 字段必须为 { 相对路径: sha256 } 对象']);
    }
    rawFiles.forEach((rawKey, rawVal) {
      final key = '$rawKey'.replaceAll('\\', '/').trim();
      final hash = '$rawVal'.trim().toLowerCase();
      final pathErr = validateRelativePath(key);
      if (pathErr != null) {
        errors.add('files 路径无效: $pathErr');
        return;
      }
      if (key == manifestFileName) {
        errors.add('files 清单不得包含 $manifestFileName 自身');
        return;
      }
      if (!_sha256Re.hasMatch(hash)) {
        errors.add('files[$key] 不是有效的 64 位小写 SHA-256 摘要');
        return;
      }
      files[key] = hash;
    });
    return (files: files, errors: errors);
  }
}
