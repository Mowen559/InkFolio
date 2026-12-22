import 'unified_source_domain.dart';

/// 模块化小程序能力工具包的统一中立资源模型（零内置商业域名/凭证）
class ToolkitResourceEntry {
  final String id;
  final String
      kind; // emby | jellyfin | fnos | tvbox_cms | tvbox_py | tvbox_cat | tvbox_jar | live_playlist | webdav | alist | alipan | quark | app_contributed_source | audio_custom_script | audio_api | audio_discover | audiobook_source
  final String domain; // video | audio | audiobook | novel | comic | tool | web
  final String originType; // user_imported | rule_registered | rule_probed
  final String ownerAppId;
  final String title;
  final String baseUrl;
  final String username;
  final String secret;
  final String remoteUserId;
  final String ext;
  final String group;
  final String spiderUrl;
  final String packId;
  final String pipeline;
  final String scriptCode;
  final bool enabled;
  final int sortOrder;
  final List<String> roles;
  final List<String> backupUrls;
  final bool proxyEnabled;
  final int updatedAtMs;
  final List<Map<String, dynamic>> cachedChannels;
  final String liveLoadStatus;
  final int liveLastLoadAtMs;
  final List<String> supportedPlatforms;
  final List<String> supportedActions;
  final List<String> supportedQualities;
  final int? lastLatencyMs;
  final int? lastOkAtMs;
  final int failCount;
  final bool sharedToPool;
  final String overriddenUrl;

  const ToolkitResourceEntry({
    required this.id,
    required this.kind,
    required this.title,
    this.domain = '',
    this.originType = UnifiedSourceDomain.originUserImported,
    this.ownerAppId = '',
    this.baseUrl = '',
    this.username = '',
    this.secret = '',
    this.remoteUserId = '',
    this.ext = '',
    this.group = '',
    this.spiderUrl = '',
    this.packId = '',
    this.pipeline = '',
    this.scriptCode = '',
    this.enabled = true,
    this.sortOrder = 100,
    this.roles = const [],
    this.backupUrls = const [],
    this.proxyEnabled = false,
    this.updatedAtMs = 0,
    this.cachedChannels = const [],
    this.liveLoadStatus = '',
    this.liveLastLoadAtMs = 0,
    this.supportedPlatforms = const [],
    this.supportedActions = const [],
    this.supportedQualities = const [],
    this.lastLatencyMs,
    this.lastOkAtMs,
    this.failCount = 0,
    this.sharedToPool = false,
    this.overriddenUrl = '',
  });

  /// 实际生效地址：优先宿主覆写地址，否则回落规则默认地址
  String get effectiveUrl => overriddenUrl.trim().isNotEmpty ? overriddenUrl.trim() : baseUrl;

  /// 判断当前音频脚本是否支持目标平台与动作（未握手过时默认放行，避免误过滤）
  bool supportsAudioRoute({String sourceTag = '', String action = 'musicUrl'}) {
    final normTag = sourceTag.trim().toLowerCase();
    if (normTag.isNotEmpty && supportedPlatforms.isNotEmpty) {
      if (!supportedPlatforms.map((e) => e.toLowerCase()).contains(normTag)) return false;
    }
    final normAct = action.trim();
    if (normAct.isNotEmpty && supportedActions.isNotEmpty) {
      if (!supportedActions.contains(normAct)) return false;
    }
    return true;
  }

  String get effectiveDomain =>
      UnifiedSourceDomain.inferDomain(explicitDomain: domain, kind: kind, group: group, roles: roles);

  List<String> get effectiveRoles =>
      roles.isNotEmpty ? roles : UnifiedSourceDomain.inferDefaultRoles(kind, effectiveDomain);

  bool get isAppContributed =>
      originType == UnifiedSourceDomain.originRuleRegistered ||
      originType == UnifiedSourceDomain.originRuleProbed ||
      ownerAppId.isNotEmpty;

  bool get isAudioDomain =>
      effectiveDomain == UnifiedSourceDomain.audio || effectiveDomain == UnifiedSourceDomain.audiobook;

  bool get isDesktopUnsupportedJar => kind == 'tvbox_jar';
  bool get isJarSpider => kind == 'tvbox_jar';
  bool get isMediaServer =>
      kind == 'emby' || kind == 'jellyfin' || kind == 'fnos';
  bool get isNetdisk =>
      kind == 'webdav' ||
      kind == 'alist' ||
      kind == 'alipan' ||
      kind == 'quark';

  String get canonicalGroup {
    if (effectiveDomain == UnifiedSourceDomain.audio) return '音乐音源';
    if (effectiveDomain == UnifiedSourceDomain.audiobook) return '有声听书';
    if (effectiveDomain == UnifiedSourceDomain.novel) return '小说书源';
    if (effectiveDomain == UnifiedSourceDomain.comic) return '漫画源';
    if (isMediaServer) return '媒体服务器';
    if (kind == 'live_playlist') return '直播频道';
    if (isNetdisk) return '网盘挂载';
    if (kind.startsWith('tvbox_')) return 'TVBox / 爬虫';
    return group.trim().isNotEmpty ? group.trim() : '其他资源';
  }

  String get badgeLabel {
    switch (kind) {
      case 'app_contributed_source':
        return ownerAppId.isNotEmpty ? '来自规则' : '规则源';
      case 'audio_custom_script':
        return '音频脚本';
      case 'audio_discover':
        return '歌单榜单';
      case 'audio_api':
        return '音频接口';
      case 'audiobook_source':
        return '听书源';
      case 'book_source':
        return '小说书源';
      case 'comic_source':
        return '漫画源';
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
    String? domain,
    String? originType,
    String? ownerAppId,
    String? title,
    String? baseUrl,
    String? username,
    String? secret,
    String? remoteUserId,
    String? ext,
    String? group,
    String? spiderUrl,
    String? packId,
    String? pipeline,
    String? scriptCode,
    bool? enabled,
    int? sortOrder,
    List<String>? roles,
    List<String>? backupUrls,
    bool? proxyEnabled,
    int? updatedAtMs,
    List<Map<String, dynamic>>? cachedChannels,
    String? liveLoadStatus,
    int? liveLastLoadAtMs,
    List<String>? supportedPlatforms,
    List<String>? supportedActions,
    List<String>? supportedQualities,
    int? lastLatencyMs,
    int? lastOkAtMs,
    int? failCount,
    bool? sharedToPool,
    String? overriddenUrl,
  }) =>
      ToolkitResourceEntry(
        id: id,
        kind: kind,
        domain: domain ?? this.domain,
        originType: originType ?? this.originType,
        ownerAppId: ownerAppId ?? this.ownerAppId,
        title: title ?? this.title,
        baseUrl: baseUrl ?? this.baseUrl,
        username: username ?? this.username,
        secret: secret ?? this.secret,
        remoteUserId: remoteUserId ?? this.remoteUserId,
        ext: ext ?? this.ext,
        group: group ?? this.group,
        spiderUrl: spiderUrl ?? this.spiderUrl,
        packId: packId ?? this.packId,
        pipeline: pipeline ?? this.pipeline,
        scriptCode: scriptCode ?? this.scriptCode,
        enabled: enabled ?? this.enabled,
        sortOrder: sortOrder ?? this.sortOrder,
        roles: roles ?? this.roles,
        backupUrls: backupUrls ?? this.backupUrls,
        proxyEnabled: proxyEnabled ?? this.proxyEnabled,
        updatedAtMs: updatedAtMs ?? this.updatedAtMs,
        cachedChannels: cachedChannels ?? this.cachedChannels,
        liveLoadStatus: liveLoadStatus ?? this.liveLoadStatus,
        liveLastLoadAtMs: liveLastLoadAtMs ?? this.liveLastLoadAtMs,
        supportedPlatforms: supportedPlatforms ?? this.supportedPlatforms,
        supportedActions: supportedActions ?? this.supportedActions,
        supportedQualities: supportedQualities ?? this.supportedQualities,
        lastLatencyMs: lastLatencyMs ?? this.lastLatencyMs,
        lastOkAtMs: lastOkAtMs ?? this.lastOkAtMs,
        failCount: failCount ?? this.failCount,
        sharedToPool: sharedToPool ?? this.sharedToPool,
        overriddenUrl: overriddenUrl ?? this.overriddenUrl,
      );

  factory ToolkitResourceEntry.fromJson(Map<String, dynamic> j) =>
      ToolkitResourceEntry(
        id: j['id']?.toString() ?? '',
        kind: j['kind']?.toString() ?? '',
        domain: j['domain']?.toString() ?? '',
        originType: j['originType']?.toString().trim().isNotEmpty == true
            ? j['originType'].toString().trim()
            : UnifiedSourceDomain.originUserImported,
        ownerAppId: j['ownerAppId']?.toString() ?? '',
        title: j['title']?.toString() ?? '',
        baseUrl: j['baseUrl']?.toString() ?? '',
        username: j['username']?.toString() ?? '',
        secret: j['secret']?.toString() ?? '',
        remoteUserId: j['remoteUserId']?.toString() ?? '',
        ext: j['ext']?.toString() ?? '',
        group: j['group']?.toString() ?? '',
        spiderUrl: j['spiderUrl']?.toString() ?? '',
        packId: j['packId']?.toString() ?? '',
        pipeline: j['pipeline']?.toString() ?? '',
        scriptCode: j['scriptCode']?.toString() ?? '',
        enabled: j['enabled'] != false,
        sortOrder: int.tryParse('${j['sortOrder'] ?? 100}') ?? 100,
        roles: j['roles'] is List
            ? (j['roles'] as List)
                .map((e) => e.toString().trim())
                .where((s) => s.isNotEmpty)
                .toList()
            : const [],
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
        liveLoadStatus: j['liveLoadStatus']?.toString() ?? '',
        liveLastLoadAtMs: int.tryParse('${j['liveLastLoadAtMs'] ?? 0}') ?? 0,
        supportedPlatforms: _strList(j['supportedPlatforms']),
        supportedActions: _strList(j['supportedActions']),
        supportedQualities: _strList(j['supportedQualities']),
        lastLatencyMs: j['lastLatencyMs'] != null ? int.tryParse('${j['lastLatencyMs']}') : null,
        lastOkAtMs: j['lastOkAtMs'] != null ? int.tryParse('${j['lastOkAtMs']}') : null,
        failCount: int.tryParse('${j['failCount'] ?? 0}') ?? 0,
        sharedToPool: j['sharedToPool'] == true,
        overriddenUrl: j['overriddenUrl']?.toString() ?? '',
      );

  static List<String> _strList(Object? raw) => raw is List
      ? raw.map((e) => e.toString().trim()).where((s) => s.isNotEmpty).toList()
      : const [];

  Map<String, dynamic> toJson({bool redactSecret = false}) => {
        'id': id,
        'kind': kind,
        'domain': effectiveDomain,
        if (originType != UnifiedSourceDomain.originUserImported) 'originType': originType,
        if (ownerAppId.isNotEmpty) 'ownerAppId': ownerAppId,
        'title': title,
        'baseUrl': baseUrl,
        'username': username,
        'secret': redactSecret ? '' : secret,
        'remoteUserId': remoteUserId,
        'ext': ext,
        'group': group,
        if (spiderUrl.isNotEmpty) 'spiderUrl': spiderUrl,
        if (packId.isNotEmpty) 'packId': packId,
        if (pipeline.isNotEmpty) 'pipeline': pipeline,
        if (scriptCode.isNotEmpty && !redactSecret) 'scriptCode': scriptCode,
        'enabled': enabled,
        'sortOrder': sortOrder,
        if (roles.isNotEmpty) 'roles': roles,
        if (backupUrls.isNotEmpty) 'backupUrls': backupUrls,
        if (proxyEnabled) 'proxyEnabled': true,
        'updatedAtMs': updatedAtMs,
        if (cachedChannels.isNotEmpty) 'cachedChannels': cachedChannels,
        if (liveLoadStatus.isNotEmpty) 'liveLoadStatus': liveLoadStatus,
        if (liveLastLoadAtMs > 0) 'liveLastLoadAtMs': liveLastLoadAtMs,
        if (supportedPlatforms.isNotEmpty) 'supportedPlatforms': supportedPlatforms,
        if (supportedActions.isNotEmpty) 'supportedActions': supportedActions,
        if (supportedQualities.isNotEmpty) 'supportedQualities': supportedQualities,
        if (lastLatencyMs != null) 'lastLatencyMs': lastLatencyMs,
        if (lastOkAtMs != null) 'lastOkAtMs': lastOkAtMs,
        if (failCount > 0) 'failCount': failCount,
        if (sharedToPool) 'sharedToPool': true,
        if (overriddenUrl.trim().isNotEmpty) 'overriddenUrl': overriddenUrl.trim(),
      };

  /// 转为 `SourceCard` / `SelectPill` 统一数据源条目（脱敏，绝不泄漏密码/Token）
  Map<String, dynamic> toSourceCardMap({bool isActive = false}) => {
        'id': id,
        'value': id,
        'kind': kind,
        'domain': effectiveDomain,
        'originType': originType,
        if (ownerAppId.isNotEmpty) 'ownerAppId': ownerAppId,
        'enabled': enabled,
        'sortOrder': sortOrder,
        'label': title,
        'title': title,
        'group': canonicalGroup,
        if (group.trim().isNotEmpty) 'subGroup': group.trim(),
        'badge': badgeLabel,
        'statusText': !enabled ? '已停用' : (isActive ? '当前使用' : (isJarSpider ? 'Spider/Jar' : '已接入')),
        'active': isActive,
        'url': baseUrl,
        if (kind == 'live_playlist') ...{
          'channelCount': cachedChannels.length,
          'liveLoadStatus': liveLoadStatus.isNotEmpty
              ? liveLoadStatus
              : (cachedChannels.isNotEmpty ? 'ready' : ''),
          'lastLoadAtMs': liveLastLoadAtMs,
        },
        if (packId.isNotEmpty) 'packId': packId,
        if (backupUrls.isNotEmpty) 'backupUrls': backupUrls,
        if (proxyEnabled) 'proxyEnabled': true,
        'metricLeft': badgeLabel,
        'metricRight': cachedChannels.isNotEmpty
            ? '${cachedChannels.length} 频道'
            : (remoteUserId.isNotEmpty ? '已认证' : '就绪'),
      };
}
