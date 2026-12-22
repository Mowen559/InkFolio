import '../toolkits/audio_search_normalizer.dart';
import '../toolkits/toolkit_models.dart';

typedef RoleNormalizer = List<Map<String, dynamic>> Function(
  dynamic raw, {
  String fallbackTag,
});

typedef RoleProbeResult = ({
  bool ok,
  int latencyMs,
  String note,
  Map<String, dynamic> meta,
});

typedef RoleProbeRunner = Future<RoleProbeResult> Function(ToolkitResourceEntry entry);

/// 微内核角色契约注册表：统一管理各领域 role 的输出归一化器与探活器
class RoleContractRegistry {
  RoleContractRegistry._();

  static final RoleContractRegistry instance = RoleContractRegistry._();

  final Map<String, RoleNormalizer> _normalizers = {};
  final Map<String, RoleProbeRunner> _probeRunners = {};
  bool _defaultsRegistered = false;

  void ensureDefaults() {
    if (_defaultsRegistered) return;
    _defaultsRegistered = true;
    registerNormalizer(
      'audio-search',
      (raw, {String fallbackTag = ''}) =>
          AudioSearchNormalizer.normalizeList(raw, fallbackSourceTag: fallbackTag),
    );
    registerNormalizer('catalog-provider', _defaultMediaListNormalizer);
    registerNormalizer('searchable-source', _defaultMediaListNormalizer);
    registerNormalizer('audiobook-source', _defaultMediaListNormalizer);
    registerNormalizer('novel-source', _defaultMediaListNormalizer);
    registerNormalizer('comic-source', _defaultMediaListNormalizer);
  }

  void registerNormalizer(String role, RoleNormalizer fn) {
    _normalizers[role.trim()] = fn;
  }

  void registerProbeRunner(String role, RoleProbeRunner fn) {
    _probeRunners[role.trim()] = fn;
  }

  RoleNormalizer? normalizerFor(String role) {
    ensureDefaults();
    return _normalizers[role.trim()];
  }

  RoleProbeRunner? probeRunnerFor(String role) {
    ensureDefaults();
    return _probeRunners[role.trim()];
  }

  List<Map<String, dynamic>> normalize(
    String role,
    dynamic raw, {
    String fallbackTag = '',
  }) {
    final norm = normalizerFor(role);
    if (norm != null) return norm(raw, fallbackTag: fallbackTag);
    if (raw is List) {
      return raw.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
    }
    return const [];
  }

  static List<Map<String, dynamic>> _defaultMediaListNormalizer(
    dynamic raw, {
    String fallbackTag = '',
  }) {
    if (raw is! List) return const [];
    final out = <Map<String, dynamic>>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final m = Map<String, dynamic>.from(item);
      final title = '${m['title'] ?? m['name'] ?? ''}'.trim();
      final id = '${m['id'] ?? m['url'] ?? ''}'.trim();
      if (title.isEmpty || id.isEmpty) continue;
      out.add({
        ...m,
        'id': id,
        'title': title,
        if (fallbackTag.isNotEmpty && '${m['sourceTag'] ?? ''}'.trim().isEmpty) 'sourceTag': fallbackTag,
      });
    }
    return out;
  }
}
