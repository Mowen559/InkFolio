/// 公共源池授权模式
enum SourceGrantMode {
  deny('deny'),
  allowAll('allowAll'),
  custom('custom');

  final String value;
  const SourceGrantMode(this.value);

  static SourceGrantMode fromString(String? raw) {
    for (final v in values) {
      if (v.value == raw?.trim()) return v;
    }
    return SourceGrantMode.deny;
  }
}

/// 单个小程序的统一外部源授权策略（支持整域 > 订阅包 > 单源三级覆盖）
class SourceGrantPolicy {
  final String appId;
  final SourceGrantMode mode;
  final Set<String> allowedDomains;
  final Set<String> allowedPackIds;
  final Set<String> deniedPackIds;
  final Set<String> allowedSourceIds;
  final Set<String> deniedSourceIds;
  final Map<String, int> perAppSortOrder;
  final int updatedAtMs;

  const SourceGrantPolicy({
    required this.appId,
    this.mode = SourceGrantMode.deny,
    this.allowedDomains = const {},
    this.allowedPackIds = const {},
    this.deniedPackIds = const {},
    this.allowedSourceIds = const {},
    this.deniedSourceIds = const {},
    this.perAppSortOrder = const {},
    this.updatedAtMs = 0,
  });

  /// 确定性三级授权真值表（不含全局 `entry.enabled` 判断）
  bool isExternalAllowed({
    required String sourceId,
    required String domain,
    String packId = '',
  }) {
    if (mode == SourceGrantMode.deny) return false;
    if (deniedSourceIds.contains(sourceId)) return false;
    if (allowedSourceIds.contains(sourceId)) return true;
    if (packId.isNotEmpty && deniedPackIds.contains(packId)) return false;
    if (packId.isNotEmpty && allowedPackIds.contains(packId)) return true;
    if (mode == SourceGrantMode.allowAll && allowedDomains.contains(domain)) return true;
    return false;
  }

  int sortOrderFor(String sourceId, int fallbackOrder) => perAppSortOrder[sourceId] ?? fallbackOrder;

  SourceGrantPolicy copyWith({
    SourceGrantMode? mode,
    Set<String>? allowedDomains,
    Set<String>? allowedPackIds,
    Set<String>? deniedPackIds,
    Set<String>? allowedSourceIds,
    Set<String>? deniedSourceIds,
    Map<String, int>? perAppSortOrder,
    int? updatedAtMs,
  }) =>
      SourceGrantPolicy(
        appId: appId,
        mode: mode ?? this.mode,
        allowedDomains: allowedDomains ?? this.allowedDomains,
        allowedPackIds: allowedPackIds ?? this.allowedPackIds,
        deniedPackIds: deniedPackIds ?? this.deniedPackIds,
        allowedSourceIds: allowedSourceIds ?? this.allowedSourceIds,
        deniedSourceIds: deniedSourceIds ?? this.deniedSourceIds,
        perAppSortOrder: perAppSortOrder ?? this.perAppSortOrder,
        updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      );

  factory SourceGrantPolicy.fromJson(String appId, Map<String, dynamic> j) => SourceGrantPolicy(
        appId: appId,
        mode: SourceGrantMode.fromString(j['mode']?.toString()),
        allowedDomains: _toSet(j['allowedDomains']),
        allowedPackIds: _toSet(j['allowedPackIds']),
        deniedPackIds: _toSet(j['deniedPackIds']),
        allowedSourceIds: _toSet(j['allowedSourceIds']),
        deniedSourceIds: _toSet(j['deniedSourceIds']),
        perAppSortOrder: j['perAppSortOrder'] is Map
            ? (j['perAppSortOrder'] as Map).map((k, v) => MapEntry('$k', int.tryParse('$v') ?? 100))
            : const {},
        updatedAtMs: int.tryParse('${j['updatedAtMs'] ?? 0}') ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'mode': mode.value,
        if (allowedDomains.isNotEmpty) 'allowedDomains': allowedDomains.toList()..sort(),
        if (allowedPackIds.isNotEmpty) 'allowedPackIds': allowedPackIds.toList()..sort(),
        if (deniedPackIds.isNotEmpty) 'deniedPackIds': deniedPackIds.toList()..sort(),
        if (allowedSourceIds.isNotEmpty) 'allowedSourceIds': allowedSourceIds.toList()..sort(),
        if (deniedSourceIds.isNotEmpty) 'deniedSourceIds': deniedSourceIds.toList()..sort(),
        if (perAppSortOrder.isNotEmpty) 'perAppSortOrder': perAppSortOrder,
        'updatedAtMs': updatedAtMs,
      };

  static Set<String> _toSet(Object? raw) => raw is List
      ? raw.map((e) => e.toString().trim()).where((s) => s.isNotEmpty).toSet()
      : const {};
}
