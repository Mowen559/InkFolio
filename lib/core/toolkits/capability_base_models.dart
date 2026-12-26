import '../../domain/models/rule.dart';

/// 标准化能力底座索引键（兼容 `tool:slug` 与纯 `slug`）
String normalizeCapabilityKey(String raw) {
  final t = raw.trim();
  if (t.isEmpty) return '';
  return t.contains(':') ? t.split(':').last.trim() : t;
}

/// 持久化登记的能力底座条目
class CapabilityBaseEntry {
  final String key;
  final String ruleId;
  final String appId;
  final String title;
  final List<String> roles;
  final List<String> customRoles;
  final bool customRolesOverridden;
  final String description;
  final String source; // market | manual | import | declaration
  final int registeredAtMs;

  const CapabilityBaseEntry({
    required this.key,
    required this.ruleId,
    this.appId = '',
    required this.title,
    this.roles = const [],
    this.customRoles = const [],
    this.customRolesOverridden = false,
    this.description = '',
    this.source = 'manual',
    this.registeredAtMs = 0,
  });

  factory CapabilityBaseEntry.fromJson(Map<String, dynamic> j) => CapabilityBaseEntry(
        key: normalizeCapabilityKey(j['key']?.toString() ?? j['ruleId']?.toString() ?? ''),
        ruleId: j['ruleId']?.toString() ?? '',
        appId: j['appId']?.toString() ?? '',
        title: j['title']?.toString() ?? '未命名底座',
        roles: _toStringList(j['roles']),
        customRoles: _toStringList(j['customRoles']),
        customRolesOverridden: j['customRolesOverridden'] == true,
        description: j['description']?.toString() ?? '',
        source: j['source']?.toString() ?? 'manual',
        registeredAtMs: (j['registeredAtMs'] is num) ? (j['registeredAtMs'] as num).toInt() : 0,
      );

  Map<String, dynamic> toJson() => {
        'key': key,
        'ruleId': ruleId,
        if (appId.isNotEmpty) 'appId': appId,
        'title': title,
        if (roles.isNotEmpty) 'roles': roles,
        if (customRoles.isNotEmpty) 'customRoles': customRoles,
        if (customRolesOverridden) 'customRolesOverridden': true,
        if (description.isNotEmpty) 'description': description,
        'source': source,
        'registeredAtMs': registeredAtMs,
      };

  static List<String> _toStringList(dynamic raw) {
    if (raw is! List) return const [];
    return raw.map((e) => '$e'.trim()).where((s) => s.isNotEmpty).toList();
  }
}

/// 侧边栏「能力底座」展示用的底座能力聚合视图
class CapabilityBaseSnapshot {
  final String key;
  final String ruleId;
  final String appId;
  final String title;
  final String version;
  final String description;
  final List<String> roles;
  final List<({String name, String description})> exportedPipelines;
  final bool enabled;
  final bool hasUiPages;
  final String source;
  final HikerRule? rule;

  const CapabilityBaseSnapshot({
    required this.key,
    required this.ruleId,
    required this.appId,
    required this.title,
    required this.version,
    required this.description,
    required this.roles,
    required this.exportedPipelines,
    required this.enabled,
    required this.hasUiPages,
    required this.source,
    this.rule,
  });
}
