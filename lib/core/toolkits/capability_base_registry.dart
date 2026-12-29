import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../../domain/models/rule.dart';
import '../database/app_database.dart';
import '../dsl/dsl_app_repository.dart';
import '../kernel/contribution_models.dart';
import '../kernel/contribution_registry.dart';
import '../kernel/hiker_adapter.dart';
import '../market/rule_import_service.dart';
import 'capability_base_models.dart';

export 'capability_base_models.dart';

class _ParsedRuleMeta {
  final String appId;
  final String description;
  final bool declaredCapability;
  final bool keepInLauncher;
  final DeepAppPackage? package;

  const _ParsedRuleMeta({required this.appId, required this.description, required this.declaredCapability, this.keepInLauncher = false, this.package});
}

/// 零硬编码动态能力底座注册中枢：负责持久化底座注册记录、屏蔽前台「小程序」展示及实时同步微内核能力
class CapabilityBaseRegistry extends ChangeNotifier {
  CapabilityBaseRegistry._();
  static final CapabilityBaseRegistry instance = CapabilityBaseRegistry._();

  static const String _storageKey = 'sys_capability_bases_v1';

  final Map<String, CapabilityBaseEntry> _entries = {};
  final Set<String> _unhiddenKeys = {};
  final Set<String> _declaredKeys = {};
  final Map<String, _ParsedRuleMeta> _metaCache = {};
  bool _loaded = false;
  Future<String?> Function(String key)? _readStorage;
  Future<void> Function(String key, String value)? _writeStorage;

  static String normalizeKey(String raw) => normalizeCapabilityKey(raw);

  @visibleForTesting
  void bindPersistenceForTesting({
    Future<String?> Function(String key)? read,
    Future<void> Function(String key, String value)? write,
  }) {
    _readStorage = read;
    _writeStorage = write;
  }

  @visibleForTesting
  void resetForTesting() {
    _entries.clear();
    _unhiddenKeys.clear();
    _declaredKeys.clear();
    _metaCache.clear();
    _loaded = false;
    _readStorage = null;
    _writeStorage = null;
    notifyListeners();
  }

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final raw = await (_readStorage != null ? _readStorage!(_storageKey) : AppDatabase.instance.getVar(_storageKey));
      if (raw == null || raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      if (decoded['entries'] is List) {
        for (final item in decoded['entries'] as List) {
          if (item is! Map) continue;
          final e = CapabilityBaseEntry.fromJson(Map<String, dynamic>.from(item));
          if (e.key.isEmpty) continue;
          final prev = _entries[e.key];
          if (prev == null) {
            _entries[e.key] = e;
          } else {
            final newer = e.registeredAtMs >= prev.registeredAtMs ? e : prev;
            final older = identical(newer, e) ? prev : e;
            final hasCustom = newer.customRolesOverridden || newer.customRoles.isNotEmpty;
            _entries[e.key] = CapabilityBaseEntry(
              key: e.key, ruleId: newer.ruleId.isNotEmpty ? newer.ruleId : older.ruleId,
              appId: newer.appId.isNotEmpty ? newer.appId : older.appId, title: newer.title,
              roles: {...older.roles, ...newer.roles}.toList(),
              customRoles: hasCustom ? newer.customRoles : older.customRoles,
              customRolesOverridden: hasCustom ? newer.customRolesOverridden : older.customRolesOverridden,
              description: newer.description.isNotEmpty ? newer.description : older.description,
              source: newer.source, registeredAtMs: newer.registeredAtMs,
            );
          }
        }
      }
      if (decoded['unhiddenKeys'] is List) {
        for (final k in decoded['unhiddenKeys'] as List) {
          final norm = normalizeKey('$k');
          if (norm.isNotEmpty) _unhiddenKeys.add(norm);
        }
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _persist() async {
    try {
      final payload = jsonEncode({
        'entries': _entries.values.map((e) => e.toJson()).toList(),
        'unhiddenKeys': _unhiddenKeys.toList()..sort(),
      });
      if (_writeStorage != null) {
        await _writeStorage!(_storageKey, payload);
      } else {
        await AppDatabase.instance.putVar(_storageKey, payload);
      }
    } catch (_) {}
  }

  _ParsedRuleMeta _inspectRule(HikerRule rule) {
    final cacheKey = '${rule.id}:${rule.version}:${rule.sourceJson?.length ?? 0}';
    final cached = _metaCache[cacheKey];
    if (cached != null) return cached;

    final typeLower = (rule.type ?? '').trim().toLowerCase();
    var declared = typeLower == 'capability' || typeLower == 'capability_base';
    var keepInLauncher = false;
    var appId = '';
    var desc = '';
    DeepAppPackage? pkg;
    final raw = (rule.sourceJson ?? '').trim();
    if (raw.isNotEmpty && raw.startsWith('{')) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final map = Map<String, dynamic>.from(decoded);
          final appMap = map['app'] is Map ? Map<String, dynamic>.from(map['app'] as Map) : const <String, dynamic>{};
          appId = '${appMap['id'] ?? ''}'.trim();
          desc = '${appMap['description'] ?? map['description'] ?? ''}'.trim();
          if (DeepAppPackage.isValidJson(map)) {
            pkg = DeepAppPackage.fromJson(map);
          }
          keepInLauncher = appMap['hiddenInLauncher'] == false || map['hiddenInLauncher'] == false;
          if (map['capabilityBase'] == true ||
              appMap['capabilityBase'] == true ||
              appMap['hiddenInLauncher'] == true ||
              '${appMap['kind'] ?? ''}'.trim().toLowerCase() == 'capability') {
            declared = true;
          }
        }
      } catch (_) {}
    }
    final result = _ParsedRuleMeta(appId: appId, description: desc, declaredCapability: declared, keepInLauncher: keepInLauncher, package: pkg);
    if (_metaCache.length > 400) _metaCache.clear();
    _metaCache[cacheKey] = result;
    return result;
  }

  Set<String> _keysForRule(HikerRule rule) {
    final meta = _inspectRule(rule);
    final rawUrl = rule.url.trim();
    final deepAppSuffix = rawUrl.startsWith('deepapp://') ? normalizeKey(rawUrl.substring('deepapp://'.length)) : '';
    return {
      normalizeKey(rule.id),
      if (meta.appId.isNotEmpty) normalizeKey(meta.appId),
      if (deepAppSuffix.isNotEmpty) deepAppSuffix,
    }..remove('');
  }

  /// 由完整规则同步或测试登记已知声明为能力底座的 ruleId/appId，避免轻量元数据丢失 `sourceJson` 时漏隐藏
  void recordDeclaredKeys(Iterable<String> rawKeys) {
    for (final k in rawKeys) {
      final norm = normalizeKey(k);
      if (norm.isNotEmpty) _declaredKeys.add(norm);
    }
  }

  Set<String> get unhiddenKeys => Set.unmodifiable(_unhiddenKeys);
  bool isDeclaredCapability(HikerRule rule) => _inspectRule(rule).declaredCapability || _keysForRule(rule).any(_declaredKeys.contains);

  /// 是否应作为纯能力底座从前台「我的程序 / 小程序管理」列表中隐藏（双重身份 hiddenInLauncher: false 始终保留）
  bool isHiddenCapabilityRule(HikerRule rule) {
    final meta = _inspectRule(rule);
    final keys = _keysForRule(rule);
    if (keys.any(_unhiddenKeys.contains)) return false;
    final entry = entryForKeys(keys);
    if (meta.keepInLauncher && entry?.source != 'manual') return false;
    if (entry != null) return true;
    return meta.declaredCapability || keys.any(_declaredKeys.contains);
  }

  bool isRegisteredKey(String idOrAppId) {
    final norm = normalizeKey(idOrAppId);
    return norm.isNotEmpty && _entries.containsKey(norm);
  }

  CapabilityBaseEntry? entryForKeys(Iterable<String> rawIds) {
    for (final raw in rawIds) {
      final norm = normalizeKey(raw);
      if (norm.isNotEmpty && _entries.containsKey(norm)) return _entries[norm];
    }
    return null;
  }

  Future<void> registerRule(
    HikerRule rule, {
    List<String> extraRoles = const [],
    String description = '',
    String source = 'manual',
  }) async {
    await ensureLoaded();
    final meta = _inspectRule(rule);
    final key = normalizeKey(meta.appId.isNotEmpty ? meta.appId : rule.id);
    if (key.isEmpty) return;

    final resolvedAppId = meta.appId.isNotEmpty
        ? meta.appId
        : (!rule.isDeepApp ? HikerAdapter.providerIdForRule(rule.id) : key);
    final prev = _entries[key] ?? _entries[normalizeKey(rule.id)];
    final mergedRoles = <String>{
      ...?prev?.roles,
      ...?meta.package?.roles,
      ...extraRoles.map((e) => e.trim()).where((e) => e.isNotEmpty),
    }.toList();

    for (final k in {key, normalizeKey(rule.id)}) {
      _unhiddenKeys.remove(k);
    }
    if (normalizeKey(rule.id) != key) _entries.remove(normalizeKey(rule.id));
    _entries[key] = CapabilityBaseEntry(
      key: key,
      ruleId: rule.id,
      appId: resolvedAppId,
      title: rule.title,
      roles: mergedRoles,
      customRoles: prev?.customRoles ?? const [],
      customRolesOverridden: prev?.customRolesOverridden ?? false,
      description: description.trim().isNotEmpty ? description.trim() : meta.description,
      source: source,
      registeredAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    await _persist();
    applyCustomRolesToKernel();
    notifyListeners();
  }

  /// 将底座移回前台「我的程序」列表展示（统一写入墓碑防止跨端同步复活）
  Future<void> unregisterToMiniApp(HikerRule rule) async {
    await ensureLoaded();
    for (final k in _keysForRule(rule)) {
      _entries.remove(k);
      _unhiddenKeys.add(k);
    }
    await _persist();
    notifyListeners();
  }

  /// 记录来自跨端同步的「移回」墓碑，防止被其他设备旧快照重新拉入能力底座
  Future<void> markUnhiddenFromSync(String rawKey) async {
    await ensureLoaded();
    final key = normalizeKey(rawKey);
    if (key.isEmpty) return;
    _entries.remove(key);
    if (_unhiddenKeys.add(key)) await _persist();
    notifyListeners();
  }

  /// 彻底移除并从本地数据库删除底座规则
  Future<void> removeAndUninstall(CapabilityBaseSnapshot snap) async {
    await ensureLoaded();
    final keys = {
      snap.key,
      normalizeKey(snap.ruleId),
      normalizeKey(snap.appId),
    }..remove('');
    for (final k in keys) {
      _entries.remove(k);
      _unhiddenKeys.remove(k);
    }
    await _persist();
    if (snap.rule != null) {
      try {
        await AppDatabase.instance.deleteRule(snap.rule!.id);
      } catch (_) {}
    }
    if (snap.appId.isNotEmpty) {
      await DslAppRepository.removeInstalledApp(snap.appId);
      ContributionRegistry.instance.unregisterPackage(snap.appId);
    }
    RuleImportService.changeNotifier.notifyRuleChanged();
    notifyListeners();
  }

  /// 仅清理能力底座注册表元数据（供规则替代清理使用，绝不删除用户源数据或凭据）
  Future<void> forgetEntryKeys(Iterable<String> rawKeys) async {
    await ensureLoaded();
    var changed = false;
    for (final raw in rawKeys) {
      final k = normalizeKey(raw);
      if (k.isEmpty) continue;
      if (_entries.remove(k) != null) changed = true;
      if (_unhiddenKeys.remove(k)) changed = true;
    }
    if (changed) {
      await _persist();
      notifyListeners();
    }
  }

  Future<void> updateCustomRoles(CapabilityBaseSnapshot snap, List<String> roles) async {
    await ensureLoaded();
    final clean = roles.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet().toList();
    final prev = _entries[snap.key];
    _entries[snap.key] = CapabilityBaseEntry(
      key: snap.key, ruleId: snap.ruleId, appId: snap.appId, title: snap.title,
      roles: prev?.roles ?? snap.roles, customRoles: clean, customRolesOverridden: true,
      description: snap.description, source: prev?.source ?? snap.source,
      registeredAtMs: prev?.registeredAtMs ?? DateTime.now().millisecondsSinceEpoch,
    );
    await _persist();
    applyCustomRolesToKernel();
    notifyListeners();
  }

  /// 来自跨端同步的能力底座条目合并写入（尊重本地移回墓碑，避免非底座应用复活）
  Future<void> upsertEntryFromSync(CapabilityBaseEntry incoming) async {
    await ensureLoaded();
    final key = normalizeKey(incoming.key);
    if (key.isEmpty || _unhiddenKeys.contains(key)) return;
    final appKey = normalizeKey(incoming.appId);
    if (appKey.isNotEmpty && _unhiddenKeys.contains(appKey)) return;
    final prev = _entries[key];
    if (prev != null && prev.registeredAtMs > incoming.registeredAtMs && incoming.registeredAtMs > 0) return;
    _entries[key] = CapabilityBaseEntry(
      key: key, ruleId: incoming.ruleId, appId: incoming.appId, title: incoming.title,
      roles: incoming.roles, customRoles: incoming.customRoles,
      customRolesOverridden: incoming.customRolesOverridden,
      description: incoming.description, source: incoming.source,
      registeredAtMs: incoming.registeredAtMs,
    );
    await _persist();
    applyCustomRolesToKernel();
    notifyListeners();
  }

  Future<void> setCapabilityEnabled(String appId, bool enabled) async {
    if (appId.trim().isEmpty) return;
    await ContributionRegistry.instance.setPackageEnabled(appId, enabled);
    applyCustomRolesToKernel();
    notifyListeners();
  }

  /// 将用户在注册表中追加或删改的自定义角色全量同步到微内核 ProviderRegistry
  void applyCustomRolesToKernel() {
    final reg = ContributionRegistry.instance;
    reg.providers.removeWhere((p) => p.id.startsWith('dynamic-role:'));
    for (final entry in _entries.values) {
      if (entry.customRoles.isEmpty) continue;
      final providerId = entry.appId.isNotEmpty ? entry.appId : entry.key;
      if (!reg.isPackageEnabled(providerId)) continue;
      for (final role in entry.customRoles) {
        final existing = reg.providers.listByRole(role, onlyEnabled: false);
        if (existing.any((p) => p.providerId == providerId)) continue;
        reg.providers.register(ContributedProviderDescriptor(
          id: 'dynamic-role:$role', providerId: providerId, role: role,
          pipeline: _defaultPipelineForRole(role), description: '动态注册能力角色（${entry.title}）',
          priority: 40, fromLegacyRole: true,
        ));
      }
    }
  }

  static String _defaultPipelineForRole(String role) => switch (role) {
        'stream-resolver' => 'resolveSharePlay',
        'metadata-provider' => 'enrichDetail',
        'magnet-provider' => 'listTorrentFiles',
        'tracker-provider' => 'loadTracking',
        'searchable-source' => 'search',
        'widget-provider' => 'listWidgets',
        'system-utility' => 'probeAll',
        'browser-provider' => 'openUrl',
        _ => role,
      };

  /// 汇总展示列表（合并显式登记记录、自带声明底座的规则、微内核包信息与自定义角色）
  List<CapabilityBaseSnapshot> buildSnapshots(List<HikerRule> allRules) {
    final byKey = <String, CapabilityBaseSnapshot>{};
    final reg = ContributionRegistry.instance;

    for (final rule in allRules) {
      if (rule.type == 'rule_interface' || rule.type == 'sub_rule') continue;
      final meta = _inspectRule(rule);
      final keys = _keysForRule(rule);
      final entry = entryForKeys(keys);
      final isBase = !keys.any(_unhiddenKeys.contains) && (entry != null || meta.declaredCapability);
      if (!isBase) continue;

      final appId = meta.appId.isNotEmpty
          ? meta.appId
          : (entry?.appId.isNotEmpty == true
              ? entry!.appId
              : (!rule.isDeepApp ? HikerAdapter.providerIdForRule(rule.id) : rule.id));
      final key = entry?.key ?? normalizeKey(meta.appId.isNotEmpty ? meta.appId : rule.id);
      final bundle = reg.bundleFor(appId) ??
          (!rule.isDeepApp
              ? (reg.bundleFor(HikerAdapter.providerIdForRule(rule.id)) ?? HikerAdapter.projectRule(rule))
              : null);
      final roles = _mergeRoles(entry: entry, pkg: meta.package, bundle: bundle);
      final pipelines = _extractPipelines(meta.package, bundle);
      final desc = (entry?.description.isNotEmpty ?? false) ? entry!.description : meta.description;
      final hasUi = meta.package != null
          ? meta.package!.pages.isNotEmpty
          : (bundle?.hasUiPages ?? ((rule.findRule?.trim().isNotEmpty ?? false) || rule.isDeepApp));

      byKey[key] = CapabilityBaseSnapshot(
        key: key,
        ruleId: rule.id,
        appId: appId,
        title: rule.title,
        version: rule.version.isNotEmpty ? rule.version : (meta.package != null ? '${meta.package!.version}' : '1'),
        description: desc,
        roles: roles,
        exportedPipelines: pipelines,
        enabled: reg.isPackageEnabled(appId),
        hasUiPages: hasUi,
        source: entry?.source ?? 'declaration',
        rule: rule,
      );
    }

    for (final entry in _entries.values) {
      final normKey = normalizeKey(entry.key);
      final appId = entry.appId.isNotEmpty ? entry.appId : normKey;
      final normApp = normalizeKey(appId);
      if (byKey.containsKey(normKey) || byKey.containsKey(normApp) || _unhiddenKeys.contains(normKey)) continue;
      if (reg.findActiveReplacementId(normKey) != null || reg.findActiveReplacementId(normApp) != null) continue;
      final bundle = reg.bundleFor(appId);
      if (entry.source == 'market' && bundle == null) continue;
      byKey[normKey] = CapabilityBaseSnapshot(
        key: normKey, ruleId: entry.ruleId, appId: appId, title: entry.title,
        version: bundle?.packageVersion ?? '1', description: entry.description,
        roles: _mergeRoles(entry: entry, bundle: bundle),
        exportedPipelines: _extractPipelines(null, bundle),
        enabled: reg.isPackageEnabled(appId), hasUiPages: false, source: entry.source,
      );
    }

    final list = byKey.values.toList()..sort((a, b) => a.title.compareTo(b.title));
    return list;
  }

  static List<String> _mergeRoles({
    CapabilityBaseEntry? entry,
    DeepAppPackage? pkg,
    ContributionBundle? bundle,
  }) {
    if (entry != null && (entry.customRolesOverridden || entry.customRoles.isNotEmpty)) {
      return entry.customRoles;
    }
    return <String>{
      ...?entry?.roles,
      ...?pkg?.roles,
      if (bundle != null) ...bundle.providers.map((p) => p.role),
    }.where((e) => e.trim().isNotEmpty).toList();
  }

  static List<({String name, String description})> _extractPipelines(
    DeepAppPackage? pkg,
    ContributionBundle? bundle,
  ) {
    final map = <String, String>{};
    final exported = pkg?.exports['pipelines'];
    if (exported is Map) {
      exported.forEach((k, v) {
        final name = '$k'.trim();
        if (name.isEmpty) return;
        final desc = (v is Map ? '${v['description'] ?? ''}' : '').trim();
        map[name] = desc;
      });
    }
    if (bundle != null) {
      for (final p in bundle.providers) {
        if (p.pipeline.trim().isEmpty) continue;
        map.putIfAbsent(p.pipeline.trim(), () => p.description.trim());
      }
      for (final tool in bundle.mcpTools) {
        if (tool.name.trim().isEmpty) continue;
        map.putIfAbsent(tool.name.trim(), () => tool.description.trim());
      }
    }
    return map.entries.map((e) => (name: e.key, description: e.value)).toList();
  }
}
