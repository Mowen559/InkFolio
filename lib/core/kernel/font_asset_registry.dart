import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'web_bundle_manifest.dart';

/// 已注册的外部纯字体包条目（供弹幕 / 阅读器 / 主题统一消费）
class RegisteredFontAsset {
  final String familyName;
  final String displayName;
  final String providerId;
  final String rootDirPath;
  final List<String> assetPaths;

  const RegisteredFontAsset({
    required this.familyName,
    required this.displayName,
    required this.providerId,
    required this.rootDirPath,
    required this.assetPaths,
  });
}

/// 纯字体资源包（`kind: "font"`）动态注册与按需 `FontLoader` 管理器
class FontAssetRegistry extends ChangeNotifier {
  FontAssetRegistry._();
  static final FontAssetRegistry instance = FontAssetRegistry._();

  final Map<String, RegisteredFontAsset> _fonts = {};
  final Set<String> _loadedFamilies = {};

  List<RegisteredFontAsset> get registeredFonts =>
      _fonts.values.toList(growable: false)..sort((a, b) => a.displayName.compareTo(b.displayName));

  bool isLoaded(String familyName) => _loadedFamilies.contains(familyName.trim());

  /// 根据已校验解压的 `kind: "font"` 清单登记所有字体家族
  void registerFontBundle({
    required WebBundleManifest manifest,
    required Directory rootDir,
  }) {
    if (manifest.kind != 'font') return;
    unregisterProvider(manifest.id, notify: false);
    for (final WebBundleFontFace face in manifest.fonts) {
      final family = 'mohai_font_${manifest.id}_${face.id}';
      _fonts[family] = RegisteredFontAsset(
        familyName: family,
        displayName: (face.label != null && face.label!.isNotEmpty)
            ? face.label!
            : '${manifest.name} · ${face.id}',
        providerId: manifest.id,
        rootDirPath: rootDir.path,
        assetPaths: face.assetPaths,
      );
    }
    notifyListeners();
  }

  void unregisterProvider(String providerId, {bool notify = true}) {
    final clean = providerId.trim();
    final before = _fonts.length;
    _fonts.removeWhere((_, v) => v.providerId == clean);
    if (notify && _fonts.length != before) notifyListeners();
  }

  /// 按需将字体字节通过 Flutter [FontLoader] 动态挂载（幂等、失败降级不抛异常）
  Future<bool> ensureFontLoaded(String familyName) async {
    final key = familyName.trim();
    if (key.isEmpty) return false;
    if (_loadedFamilies.contains(key)) return true;
    final asset = _fonts[key];
    if (asset == null) return false;
    try {
      final loader = FontLoader(key);
      var added = 0;
      for (final relPath in asset.assetPaths) {
        final file = File(p.join(asset.rootDirPath, relPath.replaceAll('/', Platform.pathSeparator)));
        if (!await file.exists()) continue;
        final bytes = await file.readAsBytes();
        if (bytes.isEmpty) continue;
        loader.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
        added++;
      }
      if (added == 0) return false;
      await loader.load();
      _loadedFamilies.add(key);
      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('[FontAssetRegistry] 加载字体 $key 失败: $e');
      return false;
    }
  }

  @visibleForTesting
  void resetForTest() {
    _fonts.clear();
    _loadedFamilies.clear();
  }
}
