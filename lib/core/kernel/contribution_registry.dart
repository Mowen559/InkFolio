import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../../domain/dsl/deep_page_models.dart';
import 'contribution_models.dart';
import 'provider_registry.dart';
import 'slot_registry.dart';
import 'viewer_registry.dart';

/// 墨海微内核统一贡献点注册中枢 (ContributionRegistry)
class ContributionRegistry extends ChangeNotifier {
  static final ContributionRegistry instance = ContributionRegistry._();
  ContributionRegistry._();

  static const String storageKey = 'mohai_kernel_contributions_prefs_v1';

  final ViewerRegistry viewers = ViewerRegistry();
  final ProviderRegistry providers = ProviderRegistry();
  final SlotAndExtensionRegistry extensions = SlotAndExtensionRegistry();

  final Map<String, ContributionBundle> _bundles = {};
  final Set<String> _disabledPackages = {};
  Future<String?> Function(String key)? _readStorage;
  Future<void> Function(String key, String value)? _writeStorage;

  void bindPersistence({
    required Future<String?> Function(String key) read,
    required Future<void> Function(String key, String value) write,
  }) {
    _readStorage = read;
    _writeStorage = write;
  }

  Future<void> loadPersistedPreferences() async {
    if (_readStorage == null) return;
    try {
      final raw = await _readStorage!(storageKey);
      if (raw == null || raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      if (decoded['viewerOverrides'] is Map) {
        viewers.importOverrides(
            Map<String, dynamic>.from(decoded['viewerOverrides'] as Map));
      }
      if (decoded['providerAssembly'] is Map) {
        providers.importAssembly(
            Map<String, dynamic>.from(decoded['providerAssembly'] as Map));
      }
      if (decoded['extensionAssembly'] is Map) {
        extensions.importAssembly(
            Map<String, dynamic>.from(decoded['extensionAssembly'] as Map));
      }
      if (decoded['disabledPackages'] is List) {
        _disabledPackages
          ..clear()
          ..addAll((decoded['disabledPackages'] as List).map((e) => '$e'));
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> savePersistedPreferences() async {
    if (_writeStorage == null) return;
    final payload = {
      'viewerOverrides': viewers.exportOverrides(),
      'providerAssembly': providers.exportAssembly(),
      'extensionAssembly': extensions.exportAssembly(),
      'disabledPackages': _disabledPackages.toList()..sort(),
    };
    await _writeStorage!(storageKey, jsonEncode(payload));
  }

  void registerBundle(ContributionBundle bundle) {
    _bundles[bundle.providerId] = bundle;
    if (_disabledPackages.contains(bundle.providerId)) return;
    _applyBundle(bundle);
    notifyListeners();
  }

  List<Map<String, dynamic>> get uiAssetPackages => _bundles.values
      .where((b) => !_disabledPackages.contains(b.providerId) && b.uiAssets.isNotEmpty)
      .map((b) => <String, dynamic>{
            'app': {'id': b.providerId, 'version': b.packageVersion},
            'contributes': {'uiAssets': b.uiAssets}
          })
      .toList();

  void registerDeepApp(DeepAppPackage pkg) =>
      registerBundle(ContributionBundle.fromDeepApp(pkg));

  void syncDeepApps(List<DeepAppPackage> apps) {
    final incomingIds = apps.map((a) => a.id).toSet();
    final staleIds = _bundles.keys
        .where((id) =>
            id != 'builtin' &&
            !id.startsWith('hiker:') &&
            !incomingIds.contains(id))
        .toList();
    for (final id in staleIds) {
      unregisterPackage(id);
    }
    for (final app in apps) {
      registerDeepApp(app);
    }
  }

  void unregisterPackage(String providerId) {
    _bundles.remove(providerId);
    viewers.unregisterByProvider(providerId);
    providers.unregisterByProvider(providerId);
    extensions.unregisterByProvider(providerId);
    notifyListeners();
  }

  Future<void> setPackageEnabled(String providerId, bool enabled) async {
    if (enabled) {
      _disabledPackages.remove(providerId);
      final existing = _bundles[providerId];
      if (existing != null) _applyBundle(existing);
    } else {
      _disabledPackages.add(providerId);
      viewers.unregisterByProvider(providerId);
      providers.unregisterByProvider(providerId);
      extensions.unregisterByProvider(providerId);
    }
    await savePersistedPreferences();
    notifyListeners();
  }

  bool isPackageEnabled(String providerId) =>
      !_disabledPackages.contains(providerId);

  Future<void> setProviderEnabled(String uniqueKey, bool enabled) async {
    providers.setEnabled(uniqueKey, enabled);
    await savePersistedPreferences();
    notifyListeners();
  }

  List<String> get registeredPackageIds => List.unmodifiable(_bundles.keys);

  ContributionBundle? bundleFor(String providerId) => _bundles[providerId];

  /// 动态查找声明了 `replaces` 替代 [targetAppId] 且当前已启用的微应用包 ID
  String? findActiveReplacementId(String targetAppId) {
    final clean = targetAppId.trim();
    if (clean.isEmpty) return null;
    for (final b in _bundles.values) {
      if (!_disabledPackages.contains(b.providerId) && b.replacedAppIds.contains(clean)) {
        return b.providerId;
      }
    }
    return null;
  }

  List<ContributionBundle> get registeredBundles => List.unmodifiable(_bundles.values);

  void notifyContributionChanged() => notifyListeners();

  void _applyBundle(ContributionBundle bundle) {
    viewers.unregisterByProvider(bundle.providerId);
    providers.unregisterByProvider(bundle.providerId);
    extensions.unregisterByProvider(bundle.providerId);

    for (final v in bundle.viewers) {
      viewers.register(v);
    }
    for (final p in bundle.providers) {
      providers.register(p);
    }
    extensions.registerBundle(bundle);
  }

  void resetAllForTest() {
    _bundles.clear();
    _disabledPackages.clear();
    viewers.clearAllForTest();
    providers.clearAllForTest();
    extensions.clearAllForTest();
    _readStorage = null;
    _writeStorage = null;
  }
}
