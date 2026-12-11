/// 模块化小程序能力工具包的统一中立资源模型（零内置商业域名/凭证）
class ToolkitResourceEntry {
  final String id;
  final String kind; // emby | jellyfin | fnos | tvbox_cms | tvbox_py | tvbox_cat | tvbox_jar | live_playlist | webdav | alist | alipan | quark
  final String title;
  final String baseUrl;
  final String username;
  final String secret;
  final String remoteUserId;
  final String ext;
  final String group;
  final String spiderUrl;
  final String packId;
  final List<String> backupUrls;
  final bool proxyEnabled;
  final int updatedAtMs;
  final List<Map<String, dynamic>> cachedChannels;

  const ToolkitResourceEntry({
    required this.id,
    required this.kind,
    required this.title,
    this.baseUrl = '',
    this.username = '',
    this.secret = '',
    this.remoteUserId = '',
    this.ext = '',
    this.group = '',
    this.spiderUrl = '',
    this.packId = '',
    this.backupUrls = const [],
    this.proxyEnabled = false,
    this.updatedAtMs = 0,
    this.cachedChannels = const [],
  });

  bool get isDesktopUnsupportedJar => kind == 'tvbox_jar';
  bool get isJarSpider => kind == 'tvbox_jar';
  bool get isMediaServer => kind == 'emby' || kind == 'jellyfin' || kind == 'fnos';
  bool get isNetdisk => kind == 'webdav' || kind == 'alist' || kind == 'alipan' || kind == 'quark';

  String get canonicalGroup {
    if (isMediaServer) return '媒体服务器';
    if (kind == 'live_playlist') return '直播频道';
    if (isNetdisk) return '网盘挂载';
    if (kind.startsWith('tvbox_')) return 'TVBox / 爬虫';
    return group.trim().isNotEmpty ? group.trim() : '其他资源';
  }

  String get badgeLabel {
    switch (kind) {
      case 'emby':
        return 'Emby';
      case 'jellyfin':
        return 'Jellyfin';
      case 'fnos':
        return '飞牛影视';
      case 'tvbox_cms':
        return 'TVBox/CMS';
      case 'tvbox_py':
        return 'TVBox/Py';
      case 'tvbox_cat':
        return 'CatVod/JS';
      case 'tvbox_js':
        return 'TVBox/JS';
      case 'tvbox_jar':
        return 'TVBox/Jar';
      case 'tvbox_parses':
        return '解析线路';
      case 'live_playlist':
        return '直播';
      case 'webdav':
        return 'WebDAV';
      case 'alist':
        return 'AList/OpenList';
      case 'alipan':
        return '阿里云盘';
      case 'quark':
        return '夸克网盘';
      default:
        return kind;
    }
  }

  ToolkitResourceEntry copyWith({
    String? title,
    String? baseUrl,
    String? username,
    String? secret,
    String? remoteUserId,
    String? ext,
    String? group,
    String? spiderUrl,
    String? packId,
    List<String>? backupUrls,
    bool? proxyEnabled,
    int? updatedAtMs,
    List<Map<String, dynamic>>? cachedChannels,
  }) =>
      ToolkitResourceEntry(
        id: id,
        kind: kind,
        title: title ?? this.title,
        baseUrl: baseUrl ?? this.baseUrl,
        username: username ?? this.username,
        secret: secret ?? this.secret,
        remoteUserId: remoteUserId ?? this.remoteUserId,
        ext: ext ?? this.ext,
        group: group ?? this.group,
        spiderUrl: spiderUrl ?? this.spiderUrl,
        packId: packId ?? this.packId,
        backupUrls: backupUrls ?? this.backupUrls,
        proxyEnabled: proxyEnabled ?? this.proxyEnabled,
        updatedAtMs: updatedAtMs ?? this.updatedAtMs,
        cachedChannels: cachedChannels ?? this.cachedChannels,
      );

  factory ToolkitResourceEntry.fromJson(Map<String, dynamic> j) => ToolkitResourceEntry(
        id: j['id']?.toString() ?? '',
        kind: j['kind']?.toString() ?? '',
        title: j['title']?.toString() ?? '',
        baseUrl: j['baseUrl']?.toString() ?? '',
        username: j['username']?.toString() ?? '',
        secret: j['secret']?.toString() ?? '',
        remoteUserId: j['remoteUserId']?.toString() ?? '',
        ext: j['ext']?.toString() ?? '',
        group: j['group']?.toString() ?? '',
        spiderUrl: j['spiderUrl']?.toString() ?? '',
        packId: j['packId']?.toString() ?? '',
        backupUrls: j['backupUrls'] is List
            ? (j['backupUrls'] as List)
                .map((e) => e.toString().trim())
                .where((s) => s.isNotEmpty)
                .toList()
            : const [],
        proxyEnabled: j['proxyEnabled'] == true,
        updatedAtMs: int.tryParse('${j['updatedAtMs'] ?? 0}') ?? 0,
        cachedChannels: j['cachedChannels'] is List
            ? (j['cachedChannels'] as List)
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
            : const [],
      );

  Map<String, dynamic> toJson({bool redactSecret = false}) => {
        'id': id,
        'kind': kind,
        'title': title,
        'baseUrl': baseUrl,
        'username': username,
        'secret': redactSecret ? '' : secret,
        'remoteUserId': remoteUserId,
        'ext': ext,
        'group': group,
        if (spiderUrl.isNotEmpty) 'spiderUrl': spiderUrl,
        if (packId.isNotEmpty) 'packId': packId,
        if (backupUrls.isNotEmpty) 'backupUrls': backupUrls,
        if (proxyEnabled) 'proxyEnabled': true,
        'updatedAtMs': updatedAtMs,
        if (cachedChannels.isNotEmpty) 'cachedChannels': cachedChannels,
      };

  /// 转为 `SourceCard` / `SelectPill` 统一数据源条目（脱敏，绝不泄漏密码/Token）
  Map<String, dynamic> toSourceCardMap({bool isActive = false}) => {
        'id': id,
        'value': id,
        'kind': kind,
        'label': title,
        'title': title,
        'group': canonicalGroup,
        if (group.trim().isNotEmpty) 'subGroup': group.trim(),
        'badge': badgeLabel,
        'statusText': isActive ? '当前使用' : (isJarSpider ? 'Spider/Jar' : '已接入'),
        'active': isActive,
        'url': baseUrl,
        if (packId.isNotEmpty) 'packId': packId,
        if (backupUrls.isNotEmpty) 'backupUrls': backupUrls,
        if (proxyEnabled) 'proxyEnabled': true,
        'metricLeft': badgeLabel,
        'metricRight': cachedChannels.isNotEmpty
            ? '${cachedChannels.length} 频道'
            : (remoteUserId.isNotEmpty ? '已认证' : '就绪'),
      };
}
