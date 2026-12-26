import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import '../player/m3u8_cleaner_service.dart';
import '../player/streaming/hls_ad_probe_helper.dart';
import 'dsl_resource_source_store.dart';
import 'toolkit_models.dart';
import 'unified_source_domain.dart';

/// 源管理「去广告增强规则插件」桥接器（严格零内置三方规则）
///
/// 将 `DslResourceSourceStore` 中已启用的 `kind: hls_ad_rule` 条目实时编译为
/// `M3u8ClearAdRule` 并注入 `M3u8CleanerService`，支持单条/批量 JSON 导入、启停与热生效。
class HlsAdRuleSourceBridge {
  HlsAdRuleSourceBridge._();

  static const String resourceKind = 'hls_ad_rule';
  static const String roleAdFilter = 'ad-filter';
  static const String defaultGroup = '去广告规则';

  static bool _attached = false;
  static String _lastSignature = '';

  /// 启动时幂等挂载监听，并在变化时自动重算去广告规则集
  static void attach() {
    if (_attached) return;
    _attached = true;
    DslResourceSourceStore.changeEpoch.addListener(() {
      unawaited(syncFromStore());
    });
    unawaited(syncFromStore());
  }

  /// 解析兼容海阔 `M3u8ClearAdRule` 的 JSON 字符串（支持单对象、数组或 `{ "rules": [...] }`）
  static List<M3u8ClearAdRule> parseRulesJson(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return const [];
    final decoded = jsonDecode(trimmed);
    final rawList = switch (decoded) {
      final List list => list,
      final Map map when map['rules'] is List => map['rules'] as List,
      final Map map => [map],
      _ => throw const FormatException('JSON 格式须为规则对象、数组或 {"rules": [...]}'),
    };
    final out = <M3u8ClearAdRule>[];
    for (final item in rawList) {
      if (item is! Map) continue;
      final m = Map<String, dynamic>.from(item);
      final name = (m['name'] ?? m['title'] ?? '').toString().trim();
      final hosts = _normalizeStringList(m['hosts'] ?? m['host']);
      final regex = _normalizeStringList(m['regex'] ?? m['patterns'] ?? m['rules']);
      if (regex.isEmpty) continue;
      out.add(M3u8ClearAdRule(name: name, hosts: hosts, regex: regex));
    }
    return out;
  }

  /// 将单条 `M3u8ClearAdRule` 转换为可存入源管理的 `ToolkitResourceEntry`
  static ToolkitResourceEntry toResourceEntry(
    M3u8ClearAdRule rule, {
    String group = defaultGroup,
  }) {
    final cleanHosts = rule.hosts.map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
    final cleanRegex = rule.regex.map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
    final title = rule.name.trim().isNotEmpty
        ? rule.name.trim()
        : (cleanHosts.isNotEmpty ? '去广 · ${cleanHosts.first}' : '去广规则');
    final digest = md5
        .convert(utf8.encode('$title|${cleanHosts.join(',')}|${cleanRegex.join('|')}'))
        .toString()
        .substring(0, 12);
    return ToolkitResourceEntry(
      id: 'ad_rule_$digest',
      kind: resourceKind,
      domain: UnifiedSourceDomain.video,
      originType: UnifiedSourceDomain.originUserImported,
      title: title,
      baseUrl: cleanHosts.join(', '),
      group: group.trim().isNotEmpty ? group.trim() : defaultGroup,
      ext: jsonEncode({'hosts': cleanHosts, 'regex': cleanRegex}),
      roles: const [roleAdFilter],
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  /// 从 `ToolkitResourceEntry` 提取 `M3u8ClearAdRule`；无法解析返回 null
  static M3u8ClearAdRule? extractRule(ToolkitResourceEntry entry) {
    if (entry.kind != resourceKind) return null;
    try {
      final rawExt = entry.ext.trim();
      final decoded = rawExt.isNotEmpty ? jsonDecode(rawExt) : const {};
      final map = decoded is Map ? Map<String, dynamic>.from(decoded) : const <String, dynamic>{};
      final extHosts = _normalizeStringList(map['hosts'] ?? map['host']);
      final fallbackHosts = entry.effectiveUrl
          .split(RegExp(r'[,;\n]'))
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      final regex = _normalizeStringList(map['regex'] ?? map['patterns']);
      if (regex.isEmpty) return null;
      return M3u8ClearAdRule(
        name: entry.title,
        hosts: extHosts.isNotEmpty ? extHosts : fallbackHosts,
        regex: regex,
      );
    } catch (_) {
      return null;
    }
  }

  /// 将给定条目列表同步编译注入 `M3u8CleanerService`（纯逻辑入口，便于单测）
  static int applyEntries(List<ToolkitResourceEntry> entries) {
    final compiled = <M3u8ClearAdRule>[];
    for (final e in entries) {
      if (!e.enabled || e.kind != resourceKind) continue;
      final rule = extractRule(e);
      if (rule != null) compiled.add(rule);
    }
    final sig = jsonEncode(
      compiled.map((r) => {'n': r.name, 'h': r.hosts, 'r': r.regex}).toList(),
    );
    M3u8CleanerService.instance.setUserAdRules(compiled);
    if (sig != _lastSignature) {
      _lastSignature = sig;
      M3u8CleanerService.instance.clear();
      HlsAdProbeHelper.clearCache();
    }
    return compiled.length;
  }

  /// 从持久化仓库加载全部已启用去广告规则并热更新至播放器清洗引擎
  static Future<int> syncFromStore() async {
    try {
      final entries = await DslResourceSourceStore.loadAll(
        kindFilter: resourceKind,
        onlyEnabled: true,
      );
      final count = applyEntries(entries);
      debugPrint('[HlsAdRuleBridge] 已同步 $count 条去广告增强规则');
      return count;
    } catch (e) {
      debugPrint('[HlsAdRuleBridge] 同步去广告规则失败: $e');
      return 0;
    }
  }

  static List<String> _normalizeStringList(dynamic raw) {
    if (raw is List) {
      return raw.map((e) => e.toString().trim()).where((s) => s.isNotEmpty).toList();
    }
    if (raw is String) {
      return raw
          .split(RegExp(r'[\r\n,]+'))
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
    }
    return const [];
  }
}
