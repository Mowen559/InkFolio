import 'dart:convert';
import '../../domain/dsl/deep_page_models.dart';
import '../../domain/models/rule.dart';
import 'dsl_resource_source_store.dart';
import 'toolkit_models.dart';
import 'unified_source_domain.dart';

/// 规则源主动注册 (`contributes.sources`) 与墨海本体主动探测 (`Probe`) 纳管服务
///
/// 职责：
/// 1. 接收小程序/规则显式声明的 `contributes.sources`，登记为可被墨海本体统一启停与排序的源条目；
/// 2. 对未显式声明的存量规则，自动探测其 `federate.sources` 与兼容规则的供源/注源能力并纳管；
/// 3. 刷新或升级规则包时严格保留用户在墨海本体已设定的 `enabled` 与 `sortOrder`。
class AppSourceManifestProber {
  AppSourceManifestProber._();

  static String scopedId(String ownerAppId, String rawSourceId) =>
      'app_${ownerAppId.trim()}__${rawSourceId.trim()}';

  /// 提取单条规则可纳入墨海本体的全部源条目（不读写数据库，纯确定性推导）
  static List<ToolkitResourceEntry> extractEntriesForRule(HikerRule rule) {
    final pkg = _tryParseDeepApp(rule.sourceJson);
    if (pkg != null) {
      final declared = _extractFromContributes(pkg, rule);
      if (declared.isNotEmpty) return declared;
      return _probeFromDeepAppPipelines(pkg, rule);
    }
    return _probeFromLegacyRule(rule);
  }

  static DeepAppPackage? _tryParseDeepApp(String? raw) {
    if (raw == null || raw.trim().isEmpty || !raw.trimLeft().startsWith('{')) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map && decoded['kind'] == 'DeepApp') {
        return DeepAppPackage.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
    return null;
  }

  static List<ToolkitResourceEntry> _extractFromContributes(DeepAppPackage pkg, HikerRule rule) {
    final rawSources = pkg.contributes['sources'];
    if (rawSources is! List || rawSources.isEmpty) return const [];
    final out = <ToolkitResourceEntry>[];
    final seen = <String>{};
    for (var i = 0; i < rawSources.length; i++) {
      final item = rawSources[i];
      if (item is! Map) continue;
      final srcId = '${item['id'] ?? ''}'.trim();
      final title = '${item['title'] ?? srcId}'.trim();
      if (srcId.isEmpty || title.isEmpty) continue;
      final id = scopedId(pkg.id, srcId);
      if (!seen.add(id)) continue;
      final domain = UnifiedSourceDomain.normalize(
        '${item['domain'] ?? _inferDomainFromPackage(pkg, rule)}',
      );
      final roles = item['roles'] is List
          ? (item['roles'] as List).map((e) => '$e'.trim()).where((s) => s.isNotEmpty).toList()
          : const <String>[];
      final declaredUrl = '${item['url'] ?? item['baseUrl'] ?? ''}'.trim();
      final pipelineName = '${item['pipeline'] ?? ''}'.trim();
      final resolvedUrl = declaredUrl.isNotEmpty
          ? declaredUrl
          : _findFederateUrl(pkg, pipelineName, srcId);
      out.add(
        ToolkitResourceEntry(
          id: id,
          kind: 'app_contributed_source',
          domain: domain,
          originType: UnifiedSourceDomain.originRuleRegistered,
          ownerAppId: pkg.id,
          title: title,
          baseUrl: resolvedUrl,
          group: UnifiedSourceDomain.labelForDomain(domain),
          ext: srcId,
          pipeline: pipelineName,
          enabled: item['enabledByDefault'] != false,
          sortOrder: int.tryParse('${item['priority'] ?? ''}') ?? ((i + 1) * 10),
          roles: roles,
          updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
    }
    return out;
  }

  static String _findFederateUrl(DeepAppPackage pkg, String pipelineName, String srcId) {
    final candidatePipes = pipelineName.isNotEmpty && pkg.pipelines.containsKey(pipelineName)
        ? [pkg.pipelines[pipelineName]!]
        : pkg.pipelines.values;
    for (final steps in candidatePipes) {
      for (final step in steps) {
        if ('${step['op'] ?? ''}'.trim() != 'federate') continue;
        final sources = step['sources'];
        if (sources is! List) continue;
        for (final s in sources.whereType<Map>()) {
          if ('${s['id'] ?? ''}'.trim() == srcId) {
            final u = '${s['url'] ?? s['baseUrl'] ?? ''}'.trim();
            if (u.isNotEmpty) return u;
          }
        }
      }
    }
    return '';
  }

  static List<ToolkitResourceEntry> _probeFromDeepAppPipelines(DeepAppPackage pkg, HikerRule rule) {
    final out = <ToolkitResourceEntry>[];
    final seen = <String>{};
    final domain = _inferDomainFromPackage(pkg, rule);
    var rank = 10;

    pkg.pipelines.forEach((pipeName, steps) {
      final lowerPipe = pipeName.toLowerCase();
      final defaultRole = domain == UnifiedSourceDomain.audio
          ? (lowerPipe.contains('resolve')
              ? 'audio-resolver'
              : (lowerPipe.contains('search') ? 'audio-search' : 'audio-discover'))
          : (lowerPipe.contains('search') ? 'searchable-source' : 'catalog-provider');
      for (final step in steps) {
        if ('${step['op'] ?? ''}'.trim() != 'federate') continue;
        final sources = step['sources'];
        if (sources is! List) continue;
        for (final src in sources.whereType<Map>()) {
          final srcId = '${src['id'] ?? ''}'.trim();
          final rawUrl = '${src['url'] ?? ''}'.trim();
          if (srcId.isEmpty) continue;
          final fullId = scopedId(pkg.id, srcId);
          if (!seen.add(fullId)) continue;
          final label = '${src['label'] ?? ''}'.trim();
          out.add(
            ToolkitResourceEntry(
              id: fullId,
              kind: 'app_contributed_source',
              domain: domain,
              originType: UnifiedSourceDomain.originRuleProbed,
              ownerAppId: pkg.id,
              title: label.isNotEmpty ? label : '${pkg.name} · $srcId',
              baseUrl: rawUrl,
              group: UnifiedSourceDomain.labelForDomain(domain),
              ext: srcId,
              pipeline: pipeName,
              sortOrder: rank,
              roles: [defaultRole],
              updatedAtMs: DateTime.now().millisecondsSinceEpoch,
            ),
          );
          rank += 10;
        }
      }
    });
    return out;
  }

  static List<ToolkitResourceEntry> _probeFromLegacyRule(HikerRule rule) {
    final title = rule.title.trim();
    if (title.isEmpty) return const [];
    final lowerTitle = title.toLowerCase();
    final lowerGroup = (rule.group ?? '').toLowerCase();
    final roles = <String>[];
    var domain = UnifiedSourceDomain.video;
    if (lowerGroup.contains('音乐') || lowerTitle.contains('音') || lowerTitle.contains('歌')) {
      domain = UnifiedSourceDomain.audio;
      if ((rule.searchUrl?.trim().isNotEmpty ?? false) || (rule.searchFind?.trim().isNotEmpty ?? false)) {
        roles.add('audio-search');
      }
      if (lowerTitle.contains('歌词')) roles.add('lyrics-provider');
    } else if (lowerGroup.contains('听书') || lowerGroup.contains('有声')) {
      domain = UnifiedSourceDomain.audiobook;
      roles.add('audiobook-source');
    } else if (lowerGroup.contains('小说') || lowerGroup.contains('书')) {
      domain = UnifiedSourceDomain.novel;
    } else if (lowerGroup.contains('漫画')) {
      domain = UnifiedSourceDomain.comic;
    } else if (rule.type == 'rule_interface' || lowerGroup.contains('解析')) {
      roles.add('stream-resolver');
    } else if ((rule.searchUrl?.trim().isNotEmpty ?? false)) {
      roles.add('searchable-source');
    }
    if (roles.isEmpty) return const [];

    return [
      ToolkitResourceEntry(
        id: scopedId(rule.id, 'main'),
        kind: 'app_contributed_source',
        domain: domain,
        originType: UnifiedSourceDomain.originRuleProbed,
        ownerAppId: rule.id,
        title: title,
        baseUrl: rule.url.trim(),
        group: UnifiedSourceDomain.labelForDomain(domain),
        ext: 'main',
        roles: roles,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    ];
  }

  static String _inferDomainFromPackage(DeepAppPackage pkg, HikerRule rule) {
    final lowerId = pkg.id.toLowerCase();
    final lowerName = pkg.name.toLowerCase();
    final lowerGroup = (rule.group ?? '').toLowerCase();
    if (pkg.roles.any((r) => r.startsWith('audio-')) ||
        lowerId.contains('music') ||
        lowerId.contains('zhenyin') ||
        lowerGroup.contains('音乐')) {
      return UnifiedSourceDomain.audio;
    }
    if (lowerGroup.contains('听书') || lowerId.contains('audiobook')) return UnifiedSourceDomain.audiobook;
    if (lowerGroup.contains('小说') || lowerName.contains('阅读')) return UnifiedSourceDomain.novel;
    if (lowerGroup.contains('漫画') || lowerName.contains('漫')) return UnifiedSourceDomain.comic;
    if (pkg.roles.contains('system-utility')) return UnifiedSourceDomain.tool;
    return UnifiedSourceDomain.video;
  }

  /// 将单条规则贡献/探测出的源增量同步到宿主统一源仓库（保留用户已有开关与优先级）
  static Future<int> syncRuleSourcesToStore(HikerRule rule) =>
      syncRuleSourcesBatch([rule]);

  /// 批量将多条规则贡献/探测出的源同步到宿主统一源仓库（仅读写一次存储）
  static Future<int> syncRuleSourcesBatch(List<HikerRule> rules) async {
    if (rules.isEmpty) return 0;
    final current = List<ToolkitResourceEntry>.from(await DslResourceSourceStore.loadAll());
    final existingById = <String, ToolkitResourceEntry>{for (final e in current) e.id: e};
    final obsoleteIds = <String>{};
    final toUpsert = <ToolkitResourceEntry>[];
    final seenUpsertIds = <String>{};

    for (final rule in rules) {
      final pkg = _tryParseDeepApp(rule.sourceJson);
      final ownerId = pkg?.id ?? rule.id;
      final discovered = extractEntriesForRule(rule);
      final nextOwnedIds = discovered.map((e) => e.id).toSet();
      for (final e in current) {
        if (e.ownerAppId == ownerId &&
            e.originType != UnifiedSourceDomain.originUserImported &&
            !nextOwnedIds.contains(e.id)) {
          obsoleteIds.add(e.id);
        }
      }
      for (final inc in discovered) {
        if (!seenUpsertIds.add(inc.id)) continue;
        final prev = existingById[inc.id];
        if (prev == null) {
          toUpsert.add(inc);
        } else {
          toUpsert.add(inc.copyWith(
            enabled: prev.enabled,
            sortOrder: prev.sortOrder,
            sharedToPool: prev.sharedToPool,
            overriddenUrl: prev.overriddenUrl,
            backupUrls: prev.backupUrls.isNotEmpty ? prev.backupUrls : inc.backupUrls,
            proxyEnabled: prev.proxyEnabled,
            group: prev.group.isNotEmpty ? prev.group : inc.group,
            secret: prev.secret.isNotEmpty ? prev.secret : inc.secret,
            supportedPlatforms: prev.supportedPlatforms.isNotEmpty ? prev.supportedPlatforms : inc.supportedPlatforms,
            supportedActions: prev.supportedActions.isNotEmpty ? prev.supportedActions : inc.supportedActions,
            supportedQualities: prev.supportedQualities.isNotEmpty ? prev.supportedQualities : inc.supportedQualities,
            lastLatencyMs: prev.lastLatencyMs ?? inc.lastLatencyMs,
            lastOkAtMs: prev.lastOkAtMs ?? inc.lastOkAtMs,
            failCount: prev.failCount,
          ));
        }
      }
    }

    if (obsoleteIds.isNotEmpty) {
      await DslResourceSourceStore.removeMany(obsoleteIds);
    }
    if (toUpsert.isEmpty) return 0;
    return DslResourceSourceStore.upsertAll(toUpsert);
  }

  /// 扫描全部已安装规则（用于首次升级或启动同步存量规则源）
  static Future<int> probeAndSyncAllRules(List<HikerRule> rules) =>
      syncRuleSourcesBatch(rules);

  /// 返回规则在宿主中枢被用户禁用的子源短 ID (`ext`)、生效优先序及宿主覆写层
  static Future<({
    Set<String> disabledSubIds,
    List<String> orderedSubIds,
    Map<String, ({String overriddenUrl, List<String> backupUrls, bool proxyEnabled})> overrides,
  })> resolveRuntimePolicy(
    String ownerAppId, {
    String domainFilter = '',
  }) async {
    final cleanOwner = ownerAppId.trim();
    if (cleanOwner.isEmpty) {
      return (
        disabledSubIds: const <String>{},
        orderedSubIds: const <String>[],
        overrides: const <String, ({String overriddenUrl, List<String> backupUrls, bool proxyEnabled})>{},
      );
    }
    final all = await DslResourceSourceStore.loadAll(
      domainFilter: domainFilter.isEmpty ? null : domainFilter,
    );
    final owned = all.where((e) => e.ownerAppId == cleanOwner).toList()
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    final disabled = <String>{};
    final ordered = <String>[];
    final overrides = <String, ({String overriddenUrl, List<String> backupUrls, bool proxyEnabled})>{};
    for (final e in owned) {
      final subId = e.ext.trim().isNotEmpty ? e.ext.trim() : e.id;
      if (!e.enabled) {
        disabled.add(subId);
      } else {
        ordered.add(subId);
      }
      if (e.overriddenUrl.trim().isNotEmpty || e.backupUrls.isNotEmpty || e.proxyEnabled) {
        overrides[subId] = (
          overriddenUrl: e.overriddenUrl.trim(),
          backupUrls: e.backupUrls,
          proxyEnabled: e.proxyEnabled,
        );
      }
    }
    return (disabledSubIds: disabled, orderedSubIds: ordered, overrides: overrides);
  }

  /// 通用将宿主覆写层（禁用、排序、URL 覆写、备用域名、代理）应用到任意 DeepApp `federate` 源列表
  static List<Map> applyHostPolicyToSources(
    List<Map> rawSources, {
    required Set<String> disabledSubIds,
    required List<String> orderedSubIds,
    Map<String, ({String overriddenUrl, List<String> backupUrls, bool proxyEnabled})> overrides = const {},
  }) {
    final filtered = rawSources
        .where((s) => !disabledSubIds.contains('${s['id'] ?? ''}'.trim()))
        .map<Map>((s) {
      final ov = overrides['${s['id'] ?? ''}'.trim()];
      if (ov == null) return s;
      final copy = Map<String, dynamic>.from(s);
      if (ov.overriddenUrl.isNotEmpty) copy['url'] = ov.overriddenUrl;
      if (ov.backupUrls.isNotEmpty) {
        final primary = '${copy['url'] ?? ''}'.trim();
        final existing = copy['urls'] is List ? (copy['urls'] as List).map((e) => '$e') : const <String>[];
        copy['urls'] = <String>{if (primary.isNotEmpty) primary, ...existing, ...ov.backupUrls}.toList();
      }
      if (ov.proxyEnabled) copy['proxyEnabled'] = true;
      return copy;
    }).toList();
    if (orderedSubIds.isEmpty) return filtered;
    final orderIndex = <String, int>{for (var i = 0; i < orderedSubIds.length; i++) orderedSubIds[i]: i};
    filtered.sort((a, b) => (orderIndex['${a['id'] ?? ''}'.trim()] ?? 1 << 20)
        .compareTo(orderIndex['${b['id'] ?? ''}'.trim()] ?? 1 << 20));
    return filtered;
  }

  /// 判断单条规则贡献/探测的子源是否在墨海本体处于启用状态（未纳管时默认放行）
  static Future<bool> isSubSourceEnabled(String ownerAppId, String subId) async {
    final cleanSub = subId.trim();
    if (ownerAppId.trim().isEmpty || cleanSub.isEmpty) return true;
    final policy = await resolveRuntimePolicy(ownerAppId);
    return !policy.disabledSubIds.contains(cleanSub);
  }
}
