import 'dart:async';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import '../player/danmaku/dynamic_danmaku_plugin_coordinator.dart';
import '../../domain/models/rule.dart';
import 'dsl_resource_source_store.dart';
import 'toolkit_models.dart';
import 'unified_source_domain.dart';

/// 源管理「弹幕能力增强」统一桥接器（方案 A：渐进收敛）
///
/// 1. 首次启动将现有两条内置兜底弹幕通道投影至 `DslResourceSourceStore`（分组「内置默认弹幕」），
///    支持在源管理中统一启停、排序、覆写镜像网关地址或删除（删除后不反复回填）；
/// 2. 将微内核已注册的 `danmaku-provider` 规则插件（如海阔/DSL 弹幕规则）以 `kind: danmaku_rule`
///    投影进源管理，并把用户的启停状态双向同步回 `DynamicDanmakuPluginCoordinator`，杜绝 DB 兜底绕过禁用。
class DanmakuSourceBridge {
  DanmakuSourceBridge._();

  static const String kindApi = 'danmaku_api';
  static const String kindRule = 'danmaku_rule';
  static const String roleDanmaku = 'danmaku-provider';
  static const String fallbackAId = 'builtin_danmaku_fallback_a';
  static const String fallbackBId = 'builtin_danmaku_fallback_b';
  static const String defaultGroup = '内置默认弹幕';
  static const String ruleGroup = '规则弹幕插件';
  static const String _seededKey = 'danmaku_defaults_seeded_v1';

  static bool _attached = false;
  static bool _syncing = false;
  static bool _fallbackAEnabled = true;
  static bool _fallbackBEnabled = true;
  static String _fallbackAGatewayOverride = '';
  static Set<String> _disabledRuleProviderIds = const {};
  static Set<String> _disabledRuleTitles = const {};
  static List<({String id, String title, List<String> candidateUrls})> _customApiEndpoints = const [];

  static bool get isFallbackAEnabled => _fallbackAEnabled;
  static bool get isFallbackBEnabled => _fallbackBEnabled;
  static String get fallbackAGatewayOverride => _fallbackAGatewayOverride;
  static List<({String id, String title, List<String> candidateUrls})> get customApiEndpoints =>
      _customApiEndpoints;

  /// 判断某规则型弹幕插件是否已被用户在源管理中手动停用
  static bool isRulePluginDisabled({String? providerId, String? title}) {
    final pid = providerId?.trim() ?? '';
    if (pid.isNotEmpty && _disabledRuleProviderIds.contains(pid)) return true;
    final normTitle = title?.trim().toLowerCase() ?? '';
    if (normTitle.isNotEmpty && _disabledRuleTitles.contains(normTitle)) return true;
    return false;
  }

  /// 生成规则插件投影条目的稳定 ID
  static String ruleEntryId(String providerId) => 'danmaku_rule_${providerId.trim()}';

  /// 测试重置入口
  @visibleForTesting
  static void resetForTest() {
    _fallbackAEnabled = true;
    _fallbackBEnabled = true;
    _fallbackAGatewayOverride = '';
    _disabledRuleProviderIds = const {};
    _disabledRuleTitles = const {};
    _customApiEndpoints = const [];
  }

  /// 启动时幂等挂载监听并执行首次投影/同步
  static void attach() {
    if (_attached) return;
    _attached = true;
    DslResourceSourceStore.changeEpoch.addListener(() {
      if (_syncing) return;
      unawaited(syncFromStore());
    });
    unawaited(_bootstrap());
  }

  static Future<void> _bootstrap() async {
    await ensureDefaultFallbacksSeeded();
    await purgePollutedProjections();
    await DynamicDanmakuPluginCoordinator.listInjectedProviders();
    await syncFromStore();
  }

  /// 清理历史回环误产生的 `danmaku_rule_hostsrc:*` / `宿主托管音源:` 重复投影脏数据
  static Future<int> purgePollutedProjections() async {
    try {
      final all = await DslResourceSourceStore.loadAll(kindFilter: kindRule);
      final badIds = <String>{
        for (final e in all)
          if (e.id.startsWith('danmaku_rule_hostsrc:') ||
              e.ownerAppId.startsWith('hostsrc:') ||
              e.title.trim().startsWith('宿主托管音源'))
            e.id,
      };
      if (badIds.isEmpty) return 0;
      _syncing = true;
      try {
        return await DslResourceSourceStore.removeMany(badIds);
      } finally {
        _syncing = false;
      }
    } catch (_) {
      return 0;
    }
  }

  /// 打开源管理时即时投影已安装弹幕规则并清理已卸载规则与历史脏投影
  static Future<void> refreshBeforeLoad(List<HikerRule> liveRules) async {
    await purgePollutedProjections();
    await DynamicDanmakuPluginCoordinator.listInjectedProviders();
    final liveIds = liveRules.map((r) => r.id.trim()).where((s) => s.isNotEmpty).toSet();
    await reconcileRemovedRules(liveIds);
    await syncFromStore();
  }

  /// 清理已卸载 `hiker:<id>` 规则遗留的 `danmaku_rule` 投影条目
  static Future<int> reconcileRemovedRules(Set<String> liveRuleIds) async {
    try {
      final existing = await DslResourceSourceStore.loadAll(kindFilter: kindRule);
      final staleIds = <String>{};
      for (final e in existing) {
        final owner = e.ownerAppId.trim();
        if (!owner.startsWith('hiker:')) continue;
        final ruleId = owner.substring('hiker:'.length);
        if (ruleId.isNotEmpty && !liveRuleIds.contains(ruleId)) staleIds.add(e.id);
      }
      if (staleIds.isEmpty) return 0;
      _syncing = true;
      try {
        return await DslResourceSourceStore.removeMany(staleIds);
      } finally {
        _syncing = false;
      }
    } catch (_) {
      return 0;
    }
  }

  /// 仅首次执行一次性写入两条内置默认兜底弹幕通道，后续尊重用户停用/覆写/删除
  static Future<void> ensureDefaultFallbacksSeeded() async {
    try {
      if (!AppDatabase.isInitialized || !AppDatabase.instance.isDatabaseOpen) return;
      final flag = (await AppDatabase.instance.getVar(_seededKey))?.trim() ?? '';
      if (flag == '1') return;
      final existing = await DslResourceSourceStore.loadAll(kindFilter: kindApi);
      final existingIds = existing.map((e) => e.id).toSet();
      final now = DateTime.now().millisecondsSinceEpoch;
      final toInsert = <ToolkitResourceEntry>[
        if (!existingIds.contains(fallbackAId))
          ToolkitResourceEntry(
            id: fallbackAId,
            kind: kindApi,
            domain: UnifiedSourceDomain.video,
            originType: UnifiedSourceDomain.originUserImported,
            title: '默认弹幕通道 A',
            baseUrl: 'https://api.danmaku.weeblify.app',
            group: defaultGroup,
            roles: const [roleDanmaku],
            sortOrder: 900,
            updatedAtMs: now,
          ),
        if (!existingIds.contains(fallbackBId))
          ToolkitResourceEntry(
            id: fallbackBId,
            kind: kindApi,
            domain: UnifiedSourceDomain.video,
            originType: UnifiedSourceDomain.originUserImported,
            title: '默认弹幕通道 B',
            baseUrl: 'https://api.bilibili.com',
            group: defaultGroup,
            roles: const [roleDanmaku],
            sortOrder: 910,
            updatedAtMs: now,
          ),
      ];
      _syncing = true;
      try {
        if (toInsert.isNotEmpty) await DslResourceSourceStore.upsertAll(toInsert);
        await AppDatabase.instance.putVar(_seededKey, '1');
      } finally {
        _syncing = false;
      }
    } catch (e) {
      debugPrint('[DanmakuSourceBridge] 初始化默认弹幕通道失败: $e');
    }
  }

  /// 将给定弹幕条目快照应用至内存态（纯逻辑入口，便于单测）
  static void applyEntries(List<ToolkitResourceEntry> entries) {
    var aEnabled = true;
    var bEnabled = true;
    var aOverride = '';
    final disabledIds = <String>{};
    final disabledTitles = <String>{};
    final customApis = <({String id, String title, List<String> candidateUrls})>[];

    for (final e in entries) {
      if (e.id == fallbackAId) {
        aEnabled = e.enabled;
        final ov = e.overriddenUrl.trim();
        if (ov.startsWith('http://') || ov.startsWith('https://')) {
          aOverride = ov.endsWith('/') ? ov.substring(0, ov.length - 1) : ov;
        }
      } else if (e.id == fallbackBId) {
        bEnabled = e.enabled;
      } else if (e.kind == kindApi && e.enabled) {
        final candidates = <String>[
          e.effectiveUrl.trim(),
          ...e.backupUrls.map((s) => s.trim()),
        ].where((u) => u.startsWith('http://') || u.startsWith('https://')).toSet().toList();
        if (candidates.isNotEmpty) {
          customApis.add((id: e.id, title: e.title, candidateUrls: candidates));
        }
      } else if (e.kind == kindRule && !e.enabled) {
        if (e.ownerAppId.trim().isNotEmpty) disabledIds.add(e.ownerAppId.trim());
        disabledIds.add(e.id.replaceFirst('danmaku_rule_', ''));
        if (e.title.trim().isNotEmpty) disabledTitles.add(e.title.trim().toLowerCase());
      }
    }

    _fallbackAEnabled = aEnabled;
    _fallbackBEnabled = bEnabled;
    _fallbackAGatewayOverride = aOverride;
    _disabledRuleProviderIds = disabledIds;
    _disabledRuleTitles = disabledTitles;
    _customApiEndpoints = List.unmodifiable(customApis);
  }

  /// 将微内核已注入的 `danmaku-provider` 规则插件投影进源管理（不覆盖用户启停态）
  static Future<void> projectInjectedRulePlugins(List<DanmakuInjectedPluginInfo> plugins) async {
    if (plugins.isEmpty) return;
    try {
      final existing = await DslResourceSourceStore.loadAll(kindFilter: kindRule);
      final byId = {for (final e in existing) e.id: e};
      final toUpsert = <ToolkitResourceEntry>[];
      final now = DateTime.now().millisecondsSinceEpoch;

      for (final p in plugins) {
        // 严禁把宿主源池物化的 hostsrc:* 条目反向投影为规则插件（防止无限嵌套回环）
        if (p.providerId.startsWith('hostsrc:')) continue;
        final id = ruleEntryId(p.providerId);
        if (byId.containsKey(id)) continue; // 保留用户已有启停/分组/排序状态
        toUpsert.add(ToolkitResourceEntry(
          id: id,
          kind: kindRule,
          domain: UnifiedSourceDomain.video,
          originType: UnifiedSourceDomain.originUserImported,
          ownerAppId: p.providerId,
          title: p.displayName.trim().isNotEmpty ? p.displayName.trim() : p.providerId,
          baseUrl: p.isHikerPlugin ? 'hiker://danmaku' : 'deepapp://${p.providerId}',
          group: ruleGroup,
          roles: const [roleDanmaku],
          enabled: p.isEnabled,
          sortOrder: 500,
          updatedAtMs: now,
        ));
      }
      if (toUpsert.isNotEmpty) {
        _syncing = true;
        try {
          await DslResourceSourceStore.upsertAll(toUpsert);
        } finally {
          _syncing = false;
        }
      }
    } catch (e) {
      debugPrint('[DanmakuSourceBridge] 投影规则弹幕插件失败: $e');
    }
  }

  /// 从持久化仓库同步默认通道状态、网关覆写与规则弹幕插件启停态
  static Future<void> syncFromStore() async {
    try {
      final entries = await DslResourceSourceStore.loadAll(kindFilter: '$kindApi,$kindRule');
      applyEntries(entries);
      // 把用户在源管理里的启停状态回写至微内核注册表（同步内存态 + 持久化）
      final injected = DynamicDanmakuPluginCoordinator.listInjectedProvidersSync();
      for (final p in injected) {
        final disabled = isRulePluginDisabled(providerId: p.providerId, title: p.displayName);
        if (p.isEnabled == disabled) {
          await DynamicDanmakuPluginCoordinator.setPluginEnabled(p, !disabled);
        }
      }
    } catch (e) {
      debugPrint('[DanmakuSourceBridge] 同步弹幕源状态失败: $e');
    }
  }
}
