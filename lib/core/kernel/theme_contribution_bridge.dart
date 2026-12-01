import '../config/appearance_config_service.dart';
import 'contribution_models.dart';
import 'contribution_registry.dart';

/// 小程序两层样式反哺桥接：
/// - Layer 1 (skin-tokens): 纳入可选皮肤列表，绝不静默覆盖用户当前全局主题；
/// - Layer 2 (component-variant / slot-template): 与宿主当前 4+3 令牌合并解析。
class ThemeContributionBridge {
  ThemeContributionBridge._();

  static List<ContributedThemeDescriptor> listAvailableSkins([ContributionRegistry? reg]) =>
      (reg ?? ContributionRegistry.instance).extensions.listSkinPackages();

  static List<ContributedThemeDescriptor> listEnabledVariantsFor(
    String target, {
    ContributionRegistry? registry,
  }) =>
      (registry ?? ContributionRegistry.instance)
          .extensions
          .listVariantThemes(onlyEnabled: true)
          .where((t) => t.target == null || t.target == target)
          .toList();

  /// 仅当用户显式在设置中选中某小程序皮肤时才应用至 AppearanceConfigService
  static Future<bool> applyContributedSkin(
    String uniqueKey, {
    ContributionRegistry? registry,
    AppearanceConfigService? appearance,
  }) async {
    final reg = registry ?? ContributionRegistry.instance;
    final appCfg = appearance ?? AppearanceConfigService.instance;
    final skin = reg.extensions.listSkinPackages().where((s) => s.uniqueKey == uniqueKey).firstOrNull;
    if (skin == null) return false;

    final mode = skin.tokens['mode'] ?? skin.tokens['surfaceMode'];
    if (mode == 'light') await appCfg.setThemeModePref(AppThemeModePref.light);
    if (mode == 'dark') await appCfg.setThemeModePref(AppThemeModePref.dark);

    final primary = skin.tokens['--primary'] ?? skin.tokens['accentColor'];
    if (primary != null && primary.isNotEmpty) {
      final parsed = int.tryParse(primary.replaceFirst('#', ''), radix: 16);
      if (parsed != null && parsed != 0) {
        await appCfg.setAccentColor(parsed <= 0xFFFFFF ? (0xFF000000 | parsed) : parsed);
      }
    }
    return true;
  }

  /// 为二级变体/插槽模板合并宿主全局外观令牌（只读继承，不反写全局）
  static Map<String, dynamic> resolveVariantWithHostTokens(
    ContributedThemeDescriptor variant, {
    AppearanceConfigService? appearance,
  }) {
    final appCfg = appearance ?? AppearanceConfigService.instance;
    final accentHex = '#${appCfg.accentColorValue.toRadixString(16).padLeft(8, '0').substring(2)}';
    return {
      ...variant.template,
      'tokens': {
        '--primary': accentHex,
        '--mode': appCfg.themeModePref.key,
        '--liquid-glass': appCfg.liquidGlassEnabled ? '1' : '0',
        ...variant.tokens,
      },
    };
  }
}
