import '../kernel/contribution_registry.dart';
import 'ui_asset_catalog.dart';
import 'ui_asset_data.dart';

/// 跨规则 UI 小组件（`contributes.uiAssets`）运行期安全模板缓存解析器。
///
/// 仅暴露已通过 [UiAssetCatalog] 安全校验（禁脚本、禁循环、禁受限宿主原语）的
/// `provider:<appId>:<kind>:<localId>` 展开模板；提供方安装/升级/禁用/卸载后自动刷新缓存。
class ExternalUiBlockResolver {
  ExternalUiBlockResolver._();

  static final Expando<_CacheEntry> _cache = Expando<_CacheEntry>();

  static Map<String, Map<String, dynamic>> resolve([ContributionRegistry? registry]) {
    final reg = registry ?? ContributionRegistry.instance;
    final packages = reg.uiAssetPackages;
    if (packages.isEmpty) {
      _cache[reg] = const _CacheEntry('', {});
      return const {};
    }
    final signature = UiAssetData.digest(packages);
    final cached = _cache[reg];
    if (cached != null && cached.signature == signature) {
      return cached.blocks;
    }

    final catalog = UiAssetCatalog(packages: packages);
    final blocks = <String, Map<String, dynamic>>{};
    for (final asset in catalog.assets) {
      final src = asset['source'];
      final preview = asset['preview'];
      if (src is Map && src['kind'] == 'provider' && preview is Map && preview['node'] is Map) {
        final id = asset['id']?.toString() ?? '';
        if (id.isNotEmpty) {
          blocks[id] = Map<String, dynamic>.from(preview['node'] as Map);
        }
      }
    }
    final frozen = Map<String, Map<String, dynamic>>.unmodifiable(blocks);
    _cache[reg] = _CacheEntry(signature, frozen);
    return frozen;
  }
}

class _CacheEntry {
  final String signature;
  final Map<String, Map<String, dynamic>> blocks;
  const _CacheEntry(this.signature, this.blocks);
}
