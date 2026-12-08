import 'ui_asset_data.dart';
import 'ui_asset_providers.dart';

class UiAssetCatalog {
  final List<Map<String, dynamic>> assets;
  final List<Map<String, dynamic>> diagnostics;
  late final String version = 'ui-assets-v1:${UiAssetData.digest({
        'assets': assets,
        'diagnostics': diagnostics
      })}';
  UiAssetCatalog._(this.assets, this.diagnostics);
  factory UiAssetCatalog({List<Map<String, dynamic>> packages = const []}) {
    final base = UiAssetData.builtins();
    final contribution = UiAssetProviders.collect(packages, base);
    final all = [...base, ...contribution.assets]
      ..sort((a, b) => (a['id'] as String).compareTo(b['id'] as String));
    return UiAssetCatalog._(all, contribution.diagnostics);
  }
}
