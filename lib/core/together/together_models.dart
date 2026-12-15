int? parseTogetherNullableInt(dynamic raw) => raw == null ? null : (raw is num ? raw.toInt() : int.tryParse('$raw'.trim()));
int parseTogetherInt(dynamic raw, [int fallback = 0]) => parseTogetherNullableInt(raw) ?? fallback;

enum TogetherRoomType {
  audio,
  video;

  static TogetherRoomType parse(dynamic raw) {
    return raw?.toString().trim().toUpperCase() == 'VIDEO'
        ? TogetherRoomType.video
        : TogetherRoomType.audio;
  }

  String get apiValue => this == TogetherRoomType.video ? 'VIDEO' : 'AUDIO';
  String get label => this == TogetherRoomType.video ? '一起看' : '一起听';
}

const Set<String> _blockedSharedHeaderKeys = {
  'cookie',
  'authorization',
  'proxy-authorization',
  'x-auth-token',
};

Map<String, String> sanitizeSharedHeaders(Map<dynamic, dynamic>? raw) {
  if (raw == null || raw.isEmpty) return const {};
  final clean = <String, String>{};
  raw.forEach((key, value) {
    final k = key?.toString().trim() ?? '';
    final v = value?.toString().trim() ?? '';
    if (k.isEmpty || v.isEmpty) return;
    if (_blockedSharedHeaderKeys.contains(k.toLowerCase())) return;
    clean[k] = v;
  });
  return clean;
}

bool isLocalRelayUrl(String? rawUrl) {
  final text = rawUrl?.trim() ?? '';
  if (text.isEmpty) return false;
  final uri = Uri.tryParse(text);
  if (uri == null || !uri.hasScheme) return false;
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return false;
  final host = uri.host.toLowerCase();
  return host == 'localhost' ||
      host == '127.0.0.1' ||
      host == '::1' ||
      host == '0.0.0.0' ||
      host.startsWith('127.');
}

/// 规则语义定位元数据：用于在直链 401/403 或房主私密网盘失效时，由成员本机同名规则重解接力
class RuleLocator {
  final String ruleId;
  final String ruleTitle;
  final String seriesTitle;
  final String searchKey;
  final String vodId;
  final int? episodeIndex;
  final String? episodeTitle;
  final String mediaKind;

  const RuleLocator({
    this.ruleId = '',
    this.ruleTitle = '',
    this.seriesTitle = '',
    this.searchKey = '',
    this.vodId = '',
    this.episodeIndex,
    this.episodeTitle,
    this.mediaKind = 'VIDEO',
  });

  bool get isValid =>
      (ruleId.trim().isNotEmpty || ruleTitle.trim().isNotEmpty) &&
      (seriesTitle.trim().isNotEmpty || searchKey.trim().isNotEmpty);

  String get effectiveQuery => searchKey.trim().isNotEmpty ? searchKey.trim() : seriesTitle.trim();

  factory RuleLocator.fromJson(Map<String, dynamic> json) => RuleLocator(
        ruleId: '${json['ruleId'] ?? json['rid'] ?? ''}'.trim(),
        ruleTitle: '${json['ruleTitle'] ?? json['rn'] ?? ''}'.trim(),
        seriesTitle: '${json['seriesTitle'] ?? json['st'] ?? ''}'.trim(),
        searchKey: '${json['searchKey'] ?? json['q'] ?? ''}'.trim(),
        vodId: '${json['vodId'] ?? json['vid'] ?? ''}'.trim(),
        episodeIndex: parseTogetherNullableInt(json['episodeIndex'] ?? json['i']),
        episodeTitle: (json['episodeTitle'] ?? json['et'])?.toString(),
        mediaKind: '${json['mediaKind'] ?? json['mk'] ?? 'VIDEO'}'.toUpperCase(),
      );

  Map<String, dynamic> toCompactJson() => {
        if (ruleId.isNotEmpty) 'rid': ruleId,
        if (ruleTitle.isNotEmpty) 'rn': ruleTitle,
        if (seriesTitle.isNotEmpty) 'st': seriesTitle,
        if (searchKey.isNotEmpty) 'q': searchKey,
        if (vodId.isNotEmpty) 'vid': vodId,
        if (episodeIndex != null) 'i': episodeIndex,
        if (episodeTitle != null && episodeTitle!.isNotEmpty) 'et': episodeTitle,
        'mk': mediaKind,
      };

  Map<String, dynamic> toMap() => {
        'ruleId': ruleId,
        'ruleTitle': ruleTitle,
        'seriesTitle': seriesTitle,
        'searchKey': searchKey,
        'vodId': vodId,
        'episodeIndex': episodeIndex,
        'episodeTitle': episodeTitle ?? '',
        'mediaKind': mediaKind,
      };
}

class TogetherMediaItem {
  final String trackId;
  final String title;
  final String artist;
  final String? coverUrl;
  final int duration;
  final String? playUrl;
  final String mediaKind;
  final String? episodeTitle;
  final int? episodeIndex;
  final Map<String, String> headers;
  final String? ruleTitle;
  final String? seriesTitle;
  final String? sourceMode;
  final String? danmakuQuery;
  final String? pickedByName;
  final RuleLocator? ruleLocator;

  const TogetherMediaItem({
    required this.trackId,
    required this.title,
    this.artist = '',
    this.coverUrl,
    this.duration = 0,
    this.playUrl,
    this.mediaKind = 'AUDIO',
    this.episodeTitle,
    this.episodeIndex,
    this.headers = const {},
    this.ruleTitle,
    this.seriesTitle,
    this.sourceMode,
    this.danmakuQuery,
    this.pickedByName,
    this.ruleLocator,
  });

  factory TogetherMediaItem.fromJson(Map<String, dynamic> json) {
    final rawHeaders = json['headers'];
    final rawLocator = json['ruleLocator'];
    final ruleTitleStr = json['ruleTitle']?.toString();
    final seriesTitleStr = json['seriesTitle']?.toString();
    final epTitleStr = json['episodeTitle']?.toString();
    final epIdx = parseTogetherNullableInt(json['episodeIndex']);
    final kind = '${json['mediaKind'] ?? 'AUDIO'}'.toUpperCase();
    RuleLocator? locator = rawLocator is Map
        ? RuleLocator.fromJson(Map<String, dynamic>.from(rawLocator))
        : null;
    if (locator == null && (ruleTitleStr?.isNotEmpty == true) && (seriesTitleStr?.isNotEmpty == true)) {
      locator = RuleLocator(
        ruleTitle: ruleTitleStr!,
        seriesTitle: seriesTitleStr!,
        episodeIndex: epIdx,
        episodeTitle: epTitleStr,
        mediaKind: kind,
      );
    }
    return TogetherMediaItem(
      trackId: '${json['trackId'] ?? ''}',
      title: '${json['title'] ?? '未命名内容'}',
      artist: '${json['artist'] ?? ''}',
      coverUrl: json['coverUrl']?.toString(),
      duration: parseTogetherInt(json['duration']),
      playUrl: json['playUrl']?.toString(),
      mediaKind: kind,
      episodeTitle: epTitleStr,
      episodeIndex: epIdx,
      headers: rawHeaders is Map ? sanitizeSharedHeaders(rawHeaders) : const {},
      ruleTitle: ruleTitleStr,
      seriesTitle: seriesTitleStr,
      sourceMode: json['sourceMode']?.toString(),
      danmakuQuery: json['danmakuQuery']?.toString(),
      pickedByName: json['pickedByName']?.toString(),
      ruleLocator: locator,
    );
  }

  Map<String, dynamic> toMap() => {
        'trackId': trackId,
        'title': title,
        'artist': artist,
        'coverUrl': coverUrl ?? '',
        'duration': duration,
        'playUrl': playUrl ?? '',
        'mediaKind': mediaKind,
        'episodeTitle': episodeTitle ?? '',
        'episodeIndex': episodeIndex,
        'headers': headers,
        'ruleTitle': ruleTitle ?? '',
        'seriesTitle': seriesTitle ?? '',
        'sourceMode': sourceMode ?? '',
        'danmakuQuery': danmakuQuery ?? '',
        'pickedByName': pickedByName ?? '',
        if (ruleLocator != null) 'ruleLocator': ruleLocator!.toMap(),
      };
}

class TogetherRoomInfo {
  final String roomId;
  final String roomName;
  final String ownerId;
  final String ownerName;
  final TogetherRoomType roomType;
  final String controlPolicy;
  final int memberCount;
  final int maxMembers;
  final String status;
  final TogetherMediaItem? currentTrack;
  final String? inviteCode;

  const TogetherRoomInfo({
    required this.roomId,
    required this.roomName,
    required this.ownerId,
    required this.ownerName,
    this.roomType = TogetherRoomType.audio,
    this.controlPolicy = 'HOST_ONLY',
    this.memberCount = 0,
    this.maxMembers = 4,
    this.status = 'ACTIVE',
    this.currentTrack,
    this.inviteCode,
  });

  factory TogetherRoomInfo.fromJson(Map<String, dynamic> json) {
    final trackRaw = json['currentTrack'];
    final rawMax = parseTogetherInt(json['maxMembers'], 4);
    return TogetherRoomInfo(
      roomId: '${json['id'] ?? json['roomId'] ?? ''}',
      roomName: '${json['name'] ?? json['roomName'] ?? '未命名房间'}',
      ownerId: '${json['ownerId'] ?? ''}',
      ownerName: '${json['ownerNickname'] ?? json['ownerName'] ?? ''}',
      roomType: TogetherRoomType.parse(json['roomType']),
      controlPolicy: '${json['controlPolicy'] ?? 'HOST_ONLY'}',
      memberCount: parseTogetherInt(json['memberCount']),
      maxMembers: rawMax > 0 ? (rawMax > 4 ? 4 : rawMax) : 4,
      status: '${json['status'] ?? 'ACTIVE'}',
      currentTrack: trackRaw is Map
          ? TogetherMediaItem.fromJson(Map<String, dynamic>.from(trackRaw))
          : null,
      inviteCode: json['inviteCode']?.toString(),
    );
  }

  Map<String, dynamic> toMap() => {
        'roomId': roomId,
        'roomName': roomName,
        'ownerId': ownerId,
        'ownerName': ownerName,
        'roomType': roomType.apiValue,
        'roomTypeLabel': roomType.label,
        'controlPolicy': controlPolicy,
        'memberCount': memberCount,
        'maxMembers': maxMembers,
        'status': status,
        'inviteCode': inviteCode ?? '',
        'currentTrack': currentTrack?.toMap(),
      };
}

class TogetherMember {
  final String userId;
  final String nickname;
  final String? avatar;
  final bool isOwner;
  final bool online;

  const TogetherMember({
    required this.userId,
    required this.nickname,
    this.avatar,
    this.isOwner = false,
    this.online = true,
  });

  factory TogetherMember.fromJson(Map<String, dynamic> json) {
    return TogetherMember(
      userId: '${json['userId'] ?? ''}',
      nickname: '${json['nickname'] ?? '成员'}',
      avatar: json['avatar']?.toString(),
      isOwner: json['isOwner'] == true || json['owner'] == true,
      online: json['online'] != false,
    );
  }

  Map<String, dynamic> toMap() => {
        'userId': userId, 'nickname': nickname, 'avatar': avatar ?? '', 'isOwner': isOwner, 'online': online,
        'roleLabel': isOwner ? '房主' : '房内同步成员', 'actionLabel': isOwner ? '房主' : '移出',
      };
}

class TogetherChatMessage {
  final String id;
  final String userId;
  final String nickname;
  final String content;
  final String type;
  final String timestamp;
  final bool isOwner;

  const TogetherChatMessage({
    required this.id,
    required this.userId,
    required this.nickname,
    required this.content,
    this.type = 'CHAT',
    this.timestamp = '',
    this.isOwner = false,
  });

  factory TogetherChatMessage.fromJson(Map<String, dynamic> json, {String ownerId = ''}) {
    final uid = '${json['userId'] ?? ''}';
    return TogetherChatMessage(
      id: '${json['id'] ?? '${uid}_${json['timestamp'] ?? ''}'}',
      userId: uid,
      nickname: '${json['nickname'] ?? '用户'}',
      content: '${json['content'] ?? ''}',
      type: '${json['type'] ?? 'CHAT'}',
      timestamp: '${json['timestamp'] ?? ''}',
      isOwner: json['isOwner'] == true || (ownerId.isNotEmpty && uid == ownerId),
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'userId': userId,
        'nickname': nickname,
        'content': content,
        'type': type,
        'timestamp': timestamp,
        'isOwner': isOwner,
      };
}

class TogetherActiveRuleMedia {
  final String title;
  final String artist;
  final String? coverUrl;
  final String playUrl;
  final String mediaKind;
  final String? episodeTitle;
  final int? episodeIndex;
  final Map<String, String> headers;
  final String? ruleTitle;
  final String? seriesTitle;
  final String? danmakuQuery;
  final int positionMs;
  final int durationMs;
  final bool isPlaying;
  final RuleLocator? ruleLocator;

  const TogetherActiveRuleMedia({
    required this.title,
    this.artist = '',
    this.coverUrl,
    required this.playUrl,
    required this.mediaKind,
    this.episodeTitle,
    this.episodeIndex,
    this.headers = const {},
    this.ruleTitle,
    this.seriesTitle,
    this.danmakuQuery,
    this.positionMs = 0,
    this.durationMs = 0,
    this.isPlaying = false,
    this.ruleLocator,
  });

  Map<String, dynamic> toSwitchPayload() {
    final locator = ruleLocator ??
        ((ruleTitle?.trim().isNotEmpty == true && seriesTitle?.trim().isNotEmpty == true)
            ? RuleLocator(
                ruleTitle: ruleTitle!.trim(),
                seriesTitle: seriesTitle!.trim(),
                episodeIndex: episodeIndex,
                episodeTitle: episodeTitle,
                mediaKind: mediaKind,
              )
            : null);
    return {
      'title': title,
      'artist': artist,
      'coverUrl': coverUrl,
      'playUrl': playUrl,
      'mediaKind': mediaKind,
      'episodeTitle': episodeTitle,
      'episodeIndex': episodeIndex,
      'duration': durationMs > 0 ? (durationMs / 1000).round() : 0,
      'position': positionMs,
      'playing': isPlaying,
      'headers': sanitizeSharedHeaders(headers),
      'ruleTitle': ruleTitle,
      'seriesTitle': seriesTitle,
      'sourceMode': isLocalRelayUrl(playUrl) ? 'LOCATOR_ONLY' : 'DIRECT_URL',
      'danmakuQuery': danmakuQuery,
      if (locator != null) 'ruleLocator': locator.toMap(),
    };
  }

  Map<String, dynamic> toMap() => {
        ...toSwitchPayload(),
        'positionMs': positionMs,
        'durationMs': durationMs,
        'isPlaying': isPlaying,
      };
}

/// 房间共享广场轻量化条目标签（支持直达 Syncplay 私人房或云端公开房）
class TogetherRoomShareItem {
  final String shareId;
  final String roomKey;
  final String roomName;
  final TogetherRoomType roomType;
  final String transportMode;
  final String controlPolicy;
  final String ownerId;
  final String ownerNickname;
  final String mediaTitle;
  final String ruleTitle;
  final String inviteToken;
  final int memberCount;
  final int maxMembers;
  final int updatedAt;

  const TogetherRoomShareItem({
    required this.shareId,
    this.roomKey = '',
    required this.roomName,
    this.roomType = TogetherRoomType.video,
    this.transportMode = 'SYNCPLAY',
    this.controlPolicy = 'HOST_ONLY',
    this.ownerId = '',
    this.ownerNickname = '房主',
    this.mediaTitle = '',
    this.ruleTitle = '',
    required this.inviteToken,
    this.memberCount = 1,
    this.maxMembers = 4,
    this.updatedAt = 0,
  });

  factory TogetherRoomShareItem.fromJson(Map<String, dynamic> json) {
    final rawMax = parseTogetherInt(json['maxMembers'], 4);
    return TogetherRoomShareItem(
      shareId: '${json['shareId'] ?? ''}'.trim(), roomKey: '${json['roomKey'] ?? ''}'.trim(),
      roomName: '${json['roomName'] ?? '未命名共享房间'}'.trim(), roomType: TogetherRoomType.parse(json['roomType']),
      transportMode: '${json['transportMode'] ?? 'SYNCPLAY'}'.trim().toUpperCase(),
      controlPolicy: '${json['controlPolicy'] ?? 'HOST_ONLY'}'.trim().toUpperCase(),
      ownerId: '${json['ownerId'] ?? ''}'.trim(), ownerNickname: '${json['ownerNickname'] ?? '房主'}'.trim(),
      mediaTitle: '${json['mediaTitle'] ?? ''}'.trim(), ruleTitle: '${json['ruleTitle'] ?? ''}'.trim(),
      inviteToken: '${json['inviteToken'] ?? ''}'.trim(),
      memberCount: parseTogetherInt(json['memberCount'], 1), maxMembers: rawMax > 0 ? (rawMax > 4 ? 4 : rawMax) : 4,
      updatedAt: parseTogetherInt(json['updatedAt']),
    );
  }

  Map<String, dynamic> toMap() => {
        'shareId': shareId,
        'roomKey': roomKey,
        'roomName': roomName,
        'roomType': roomType.apiValue,
        'roomTypeLabel': roomType.label,
        'transportMode': transportMode,
        'controlPolicy': controlPolicy,
        'ownerId': ownerId,
        'ownerNickname': ownerNickname,
        'mediaTitle': mediaTitle,
        'ruleTitle': ruleTitle,
        'displayTitle': mediaTitle.isNotEmpty ? '$mediaTitle · $roomName' : roomName,
        'subtitle': '房主 $ownerNickname · ${roomType.label} · $memberCount/$maxMembers人${memberCount >= maxMembers ? '（已满）' : '在线'}',
        'inviteToken': inviteToken,
        'memberCount': memberCount,
        'maxMembers': maxMembers,
        'isFull': memberCount >= maxMembers,
        'updatedAt': updatedAt,
      };
}
