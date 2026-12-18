import 'dart:convert';
import '../database/app_database.dart';
import 'syncplay_ack_tracker.dart';
import 'together_models.dart';
import 'together_transport.dart';

const String kTogetherBookmarksStorageKey = '__together_room_bookmarks_v1__';
const String kTogetherRelaySettingsStorageKey = '__together_relay_settings_v1__';
const String kTogetherActiveSessionStorageKey = '__together_active_session_v1__';
const String _kDomainPrefUpdatedAtKey = 'sys_domain_sync_pref_updated_at';

typedef VarReader = Future<String?> Function(String key);
typedef VarWriter = Future<void> Function(String key, String value);

class TogetherRelaySettings {
  final String customEndpoint;
  final TogetherControlMode defaultControlMode;

  const TogetherRelaySettings({
    this.customEndpoint = '',
    this.defaultControlMode = TogetherControlMode.hostOnly,
  });

  String get effectiveEndpoint =>
      parseSyncPlayEndpoint(customEndpoint) != null ? customEndpoint.trim() : defaultSyncPlayEndpoint;

  factory TogetherRelaySettings.fromJson(Map<String, dynamic> json) => TogetherRelaySettings(
        customEndpoint: '${json['customEndpoint'] ?? ''}'.trim(),
        defaultControlMode: TogetherControlMode.parse(json['defaultControlMode']),
      );

  Map<String, dynamic> toJson() => {
        'customEndpoint': customEndpoint,
        'defaultControlMode': defaultControlMode.apiValue,
      };
}

class TogetherRoomBookmark {
  final String bookmarkId;
  final String roomKey;
  final String roomName;
  final TogetherRoomType roomType;
  final TogetherTransportMode transportMode;
  final TogetherControlMode controlMode;
  final String endpoint;
  final String inviteToken;
  final bool isHostOwner;
  final String hostSecret;
  final String ownerFingerprint;
  final bool pinned;
  final String lastMediaTitle;
  final String lastEpisodeTitle;
  final int lastPositionMs;
  final RuleLocator? lastRuleLocator;
  final int updatedAtMs;

  const TogetherRoomBookmark({
    required this.bookmarkId,
    required this.roomKey,
    required this.roomName,
    this.roomType = TogetherRoomType.video,
    this.transportMode = TogetherTransportMode.syncplay,
    this.controlMode = TogetherControlMode.hostOnly,
    this.endpoint = defaultSyncPlayEndpoint,
    this.inviteToken = '',
    this.isHostOwner = false,
    this.hostSecret = '',
    this.ownerFingerprint = '',
    this.pinned = false,
    this.lastMediaTitle = '',
    this.lastEpisodeTitle = '',
    this.lastPositionMs = 0,
    this.lastRuleLocator,
    this.updatedAtMs = 0,
  });

  TogetherRoomBookmark copyWith({
    String? roomName,
    TogetherRoomType? roomType,
    TogetherControlMode? controlMode,
    String? endpoint,
    String? inviteToken,
    bool? pinned,
    String? lastMediaTitle,
    String? lastEpisodeTitle,
    int? lastPositionMs,
    RuleLocator? lastRuleLocator,
    int? updatedAtMs,
  }) =>
      TogetherRoomBookmark(
        bookmarkId: bookmarkId,
        roomKey: roomKey,
        roomName: roomName ?? this.roomName,
        roomType: roomType ?? this.roomType,
        transportMode: transportMode,
        controlMode: controlMode ?? this.controlMode,
        endpoint: endpoint ?? this.endpoint,
        inviteToken: inviteToken ?? this.inviteToken,
        isHostOwner: isHostOwner,
        hostSecret: hostSecret,
        ownerFingerprint: ownerFingerprint,
        pinned: pinned ?? this.pinned,
        lastMediaTitle: lastMediaTitle ?? this.lastMediaTitle,
        lastEpisodeTitle: lastEpisodeTitle ?? this.lastEpisodeTitle,
        lastPositionMs: lastPositionMs ?? this.lastPositionMs,
        lastRuleLocator: lastRuleLocator ?? this.lastRuleLocator,
        updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      );

  factory TogetherRoomBookmark.fromJson(Map<String, dynamic> json) => TogetherRoomBookmark(
        bookmarkId: '${json['bookmarkId'] ?? json['roomKey'] ?? ''}',
        roomKey: '${json['roomKey'] ?? ''}',
        roomName: '${json['roomName'] ?? '固定私人房'}',
        roomType: TogetherRoomType.parse(json['roomType']),
        transportMode: TogetherTransportMode.parse(json['transportMode'] ?? 'syncplay'),
        controlMode: TogetherControlMode.parse(json['controlMode']),
        endpoint: '${json['endpoint'] ?? defaultSyncPlayEndpoint}',
        inviteToken: '${json['inviteToken'] ?? ''}',
        isHostOwner: json['isHostOwner'] == true,
        hostSecret: '${json['hostSecret'] ?? ''}',
        ownerFingerprint: '${json['ownerFingerprint'] ?? ''}',
        pinned: json['pinned'] == true,
        lastMediaTitle: '${json['lastMediaTitle'] ?? ''}',
        lastEpisodeTitle: '${json['lastEpisodeTitle'] ?? ''}',
        lastPositionMs: (json['lastPositionMs'] as num?)?.toInt() ?? 0,
        lastRuleLocator: json['lastRuleLocator'] is Map
            ? RuleLocator.fromJson(Map<String, dynamic>.from(json['lastRuleLocator'] as Map))
            : null,
        updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'bookmarkId': bookmarkId,
        'roomKey': roomKey,
        'roomName': roomName,
        'roomType': roomType.apiValue,
        'transportMode': transportMode.apiValue,
        'controlMode': controlMode.apiValue,
        'endpoint': endpoint,
        'inviteToken': inviteToken,
        'isHostOwner': isHostOwner,
        'hostSecret': hostSecret,
        'ownerFingerprint': ownerFingerprint,
        'pinned': pinned,
        'lastMediaTitle': lastMediaTitle,
        'lastEpisodeTitle': lastEpisodeTitle,
        'lastPositionMs': lastPositionMs,
        if (lastRuleLocator != null) 'lastRuleLocator': lastRuleLocator!.toMap(),
        'updatedAtMs': updatedAtMs,
      };

  Map<String, dynamic> toPublicMap() => {
        'bookmarkId': bookmarkId,
        'roomKey': roomKey,
        'roomName': roomName,
        'roomType': roomType.apiValue,
        'roomTypeLabel': roomType.label,
        'transportMode': transportMode.apiValue,
        'controlMode': controlMode.apiValue,
        'controlModeLabel': controlMode.label,
        'endpoint': endpoint,
        'inviteToken': inviteToken,
        'isHostOwner': isHostOwner,
        'pinned': pinned,
        'lastMediaTitle': lastMediaTitle,
        'lastEpisodeTitle': lastEpisodeTitle,
        'lastPositionMs': lastPositionMs,
        'subtitle': lastMediaTitle.isNotEmpty
            ? '上次播放: $lastMediaTitle${lastEpisodeTitle.isNotEmpty ? ' · $lastEpisodeTitle' : ''}'
            : '${roomType.label} · ${isHostOwner ? '我创建的永久房' : '已收藏固定房'}',
      };
}

class TogetherActiveSession {
  final String roomId;
  final String bookmarkId;
  final TogetherTransportMode transportMode;
  final int updatedAtMs;
  final bool cleared;

  const TogetherActiveSession({
    this.roomId = '',
    this.bookmarkId = '',
    this.transportMode = TogetherTransportMode.syncplay,
    this.updatedAtMs = 0,
    this.cleared = false,
  });

  bool get isActive =>
      !cleared && (roomId.trim().isNotEmpty || bookmarkId.trim().isNotEmpty);

  factory TogetherActiveSession.fromJson(Map<String, dynamic> json) =>
      TogetherActiveSession(
        roomId: '${json['roomId'] ?? ''}'.trim(),
        bookmarkId: '${json['bookmarkId'] ?? ''}'.trim(),
        transportMode: TogetherTransportMode.parse(json['transportMode']),
        updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
        cleared: json['cleared'] == true,
      );

  Map<String, dynamic> toJson() => {
        'roomId': roomId,
        'bookmarkId': bookmarkId,
        'transportMode': transportMode.apiValue,
        'updatedAtMs': updatedAtMs,
        'cleared': cleared,
      };
}

/// 端侧固定房间书签与中继设置持久化仓储（存入 AppDatabase.hk_storage，免疫清理缓存）
class TogetherBookmarkStore {
  TogetherBookmarkStore({
    VarReader? readVar,
    VarWriter? writeVar,
    void Function()? onChanged,
  })  : _readVar = readVar ?? ((k) => AppDatabase.instance.getVar(k)),
        _writeVar = writeVar ?? ((k, v) => AppDatabase.instance.putVar(k, v)),
        _usesDefaultDb = readVar == null && writeVar == null,
        _onChanged = onChanged;

  final VarReader _readVar;
  final VarWriter _writeVar;
  final bool _usesDefaultDb;
  final void Function()? _onChanged;

  Future<List<TogetherRoomBookmark>> loadBookmarks() async {
    try {
      final raw = await _readVar(kTogetherBookmarksStorageKey);
      if (raw == null || raw.trim().isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final items = decoded
          .whereType<Map>()
          .map((m) => TogetherRoomBookmark.fromJson(Map<String, dynamic>.from(m)))
          .where((b) => b.roomKey.isNotEmpty)
          .toList();
      items.sort((a, b) {
        if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
        return b.updatedAtMs.compareTo(a.updatedAtMs);
      });
      return items;
    } catch (_) {
      return const [];
    }
  }

  Future<void> _saveAll(List<TogetherRoomBookmark> items) async {
    await _writeVar(
      kTogetherBookmarksStorageKey,
      jsonEncode(items.map((e) => e.toJson()).toList()),
    );
    await _markSyncedMutation();
  }

  Future<void> _markSyncedMutation() async {
    if (_usesDefaultDb) {
      await _writeVar(
        _kDomainPrefUpdatedAtKey,
        '${DateTime.now().millisecondsSinceEpoch}',
      );
    }
    _onChanged?.call();
  }

  Future<List<TogetherRoomBookmark>> upsertBookmark(TogetherRoomBookmark bookmark) async {
    final current = List<TogetherRoomBookmark>.of(await loadBookmarks());
    final idx = current.indexWhere((b) => b.bookmarkId == bookmark.bookmarkId || b.roomKey == bookmark.roomKey);
    if (idx >= 0) {
      current[idx] = bookmark;
    } else {
      current.insert(0, bookmark);
    }
    if (current.length > 50) current.removeRange(50, current.length);
    await _saveAll(current);
    return await loadBookmarks();
  }

  Future<List<TogetherRoomBookmark>> deleteBookmark(String bookmarkId) async {
    final current = List<TogetherRoomBookmark>.of(await loadBookmarks())
      ..removeWhere((b) => b.bookmarkId == bookmarkId || b.roomKey == bookmarkId);
    await _saveAll(current);
    return current;
  }

  Future<List<TogetherRoomBookmark>> togglePinned(String bookmarkId) async {
    final current = List<TogetherRoomBookmark>.of(await loadBookmarks());
    final idx = current.indexWhere((b) => b.bookmarkId == bookmarkId || b.roomKey == bookmarkId);
    if (idx < 0) return current;
    current[idx] = current[idx].copyWith(
      pinned: !current[idx].pinned,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    await _saveAll(current);
    return await loadBookmarks();
  }

  Future<List<TogetherRoomBookmark>> renameBookmark(String bookmarkId, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return loadBookmarks();
    final current = List<TogetherRoomBookmark>.of(await loadBookmarks());
    final idx = current.indexWhere((b) => b.bookmarkId == bookmarkId || b.roomKey == bookmarkId);
    if (idx < 0) return current;
    current[idx] = current[idx].copyWith(
      roomName: trimmed,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    await _saveAll(current);
    return await loadBookmarks();
  }

  Future<void> updateLastMedia({
    required String roomKey,
    required String mediaTitle,
    String episodeTitle = '',
    int positionMs = 0,
    RuleLocator? locator,
  }) async {
    final current = List<TogetherRoomBookmark>.of(await loadBookmarks());
    final idx = current.indexWhere((b) => b.roomKey == roomKey);
    if (idx < 0) return;
    current[idx] = current[idx].copyWith(
      lastMediaTitle: mediaTitle,
      lastEpisodeTitle: episodeTitle,
      lastPositionMs: positionMs,
      lastRuleLocator: locator,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    await _saveAll(current);
  }

  Future<TogetherRelaySettings> loadRelaySettings() async {
    try {
      final raw = await _readVar(kTogetherRelaySettingsStorageKey);
      if (raw == null || raw.trim().isEmpty) return const TogetherRelaySettings();
      final decoded = jsonDecode(raw);
      return decoded is Map
          ? TogetherRelaySettings.fromJson(Map<String, dynamic>.from(decoded))
          : const TogetherRelaySettings();
    } catch (_) {
      return const TogetherRelaySettings();
    }
  }

  Future<TogetherRelaySettings> saveRelaySettings(TogetherRelaySettings settings) async {
    await _writeVar(kTogetherRelaySettingsStorageKey, jsonEncode(settings.toJson()));
    await _markSyncedMutation();
    return settings;
  }

  Future<TogetherActiveSession?> loadActiveSession() async {
    try {
      final raw = await _readVar(kTogetherActiveSessionStorageKey);
      if (raw == null || raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      return decoded is Map
          ? TogetherActiveSession.fromJson(Map<String, dynamic>.from(decoded))
          : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> saveActiveSession(TogetherActiveSession session) async {
    await _writeVar(kTogetherActiveSessionStorageKey, jsonEncode(session.toJson()));
    await _markSyncedMutation();
  }

  Future<void> clearActiveSession() => saveActiveSession(TogetherActiveSession(
        cleared: true,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      ));

  /// 跨端合并写回本地存储（静默更新，不反写域时间戳或触发反向云推送循环）
  Future<void> applyMergedSyncState({
    List<TogetherRoomBookmark>? bookmarks,
    TogetherRelaySettings? relaySettings,
    TogetherActiveSession? activeSession,
  }) async {
    if (bookmarks != null) {
      await _writeVar(
        kTogetherBookmarksStorageKey,
        jsonEncode(bookmarks.map((e) => e.toJson()).toList()),
      );
    }
    if (relaySettings != null) {
      await _writeVar(
        kTogetherRelaySettingsStorageKey,
        jsonEncode(relaySettings.toJson()),
      );
    }
    if (activeSession != null) {
      await _writeVar(
        kTogetherActiveSessionStorageKey,
        jsonEncode(activeSession.toJson()),
      );
    }
  }
}
