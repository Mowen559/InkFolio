import 'rule_locator_resolver.dart';
import 'syncplay_ack_tracker.dart';
import 'syncplay_transport_adapter.dart';
import 'together_bookmark_store.dart';
import 'together_models.dart';
import 'together_party_codec.dart';
import 'together_room_api.dart';
import 'together_transport.dart';

/// 持久私人房构建、口令识别加房、节点配置及规则定位重解辅助器（保持主服务轻量化）
class TogetherRoomPersistentHelper {
  static Future<({TogetherRoomBookmark bookmark, List<TogetherRoomBookmark> bookmarks})> createPersistentBookmark({
    required TogetherBookmarkStore store,
    required TogetherRelaySettings relaySettings,
    required TogetherAuthSnapshot auth,
    required String roomName,
    required TogetherRoomType roomType,
    required TogetherControlMode controlMode,
  }) async {
    final endpoint = relaySettings.effectiveEndpoint;
    final roomKey = generatePersistentRoomKey();
    final secret = generateHostSecret();
    final fp = computeHostFingerprint(secret);
    final cleanName = roomName.trim().isEmpty ? '${auth.nickname}的固定${roomType.label}房' : roomName.trim();
    final invite = createDcPartyInvite(DcPartyInvite(
      endPoint: endpoint,
      roomKey: roomKey,
      roomName: cleanName,
      roomType: roomType,
      controlMode: controlMode,
      ownerFingerprint: fp,
    ));
    final bookmark = TogetherRoomBookmark(
      bookmarkId: roomKey,
      roomKey: roomKey,
      roomName: cleanName,
      roomType: roomType,
      transportMode: TogetherTransportMode.syncplay,
      controlMode: controlMode,
      endpoint: endpoint,
      inviteToken: invite,
      isHostOwner: true,
      hostSecret: secret,
      ownerFingerprint: fp,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    final bookmarks = await store.upsertBookmark(bookmark);
    return (bookmark: bookmark, bookmarks: bookmarks);
  }

  static Future<({TogetherRoomBookmark? bookmark, List<TogetherRoomBookmark> bookmarks, String? error})>
      upsertFromInviteToken({
    required TogetherBookmarkStore store,
    required List<TogetherRoomBookmark> existingList,
    required String rawToken,
  }) async {
    final parsed = parseDcPartyInvite(rawToken.trim());
    if (parsed == null) {
      return (bookmark: null, bookmarks: existingList, error: '永久房间口令无效或已损坏，请向房主重新索取');
    }
    final existing = existingList.where((b) => b.roomKey == parsed.roomKey).firstOrNull;
    final bookmark = TogetherRoomBookmark(
      bookmarkId: parsed.roomKey,
      roomKey: parsed.roomKey,
      roomName: existing?.roomName.isNotEmpty == true ? existing!.roomName : parsed.roomName,
      roomType: parsed.roomType,
      transportMode: TogetherTransportMode.syncplay,
      controlMode: parsed.controlMode,
      endpoint: parsed.endPoint,
      inviteToken: rawToken.trim(),
      isHostOwner: existing?.isHostOwner ?? false,
      hostSecret: existing?.hostSecret ?? '',
      ownerFingerprint: parsed.ownerFingerprint,
      pinned: existing?.pinned ?? false,
      lastMediaTitle: existing?.lastMediaTitle ?? '',
      lastEpisodeTitle: existing?.lastEpisodeTitle ?? '',
      lastPositionMs: existing?.lastPositionMs ?? 0,
      lastRuleLocator: existing?.lastRuleLocator,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    final bookmarks = await store.upsertBookmark(bookmark);
    return (bookmark: bookmark, bookmarks: bookmarks, error: null);
  }

  static TogetherRoomInfo buildRoomInfoFromBookmark(TogetherRoomBookmark b, TogetherAuthSnapshot auth) {
    return TogetherRoomInfo(
      roomId: b.roomKey,
      roomName: b.roomName,
      ownerId: b.isHostOwner ? (auth.userId.isNotEmpty ? auth.userId : b.ownerFingerprint) : b.ownerFingerprint,
      ownerName: b.isHostOwner ? auth.nickname : '房主',
      roomType: b.roomType,
      controlPolicy: b.controlMode.apiValue,
      status: 'ACTIVE',
      inviteCode: b.inviteToken,
    );
  }

  static Future<({SyncplayTransportAdapter adapter, TogetherRoomInfo room, String endpoint})> connectBookmarkAdapter({
    required TogetherRoomBookmark bookmark,
    required TogetherAuthSnapshot auth,
    required TogetherRelaySettings relaySettings,
    required SyncplayTransportFactory? factory,
    required void Function(SyncplayTransportAdapter adapter) bindAdapter,
  }) async {
    final room = buildRoomInfoFromBookmark(bookmark, auth);
    final endpoint = bookmark.endpoint.isNotEmpty ? bookmark.endpoint : relaySettings.effectiveEndpoint;
    final adapter = SyncplayTransportAdapter(transportFactory: factory);
    bindAdapter(adapter);
    await adapter.connect(TogetherConnectParams(
      room: room,
      nickname: auth.nickname,
      userId: auth.userId,
      endpoint: endpoint,
      isHost: bookmark.isHostOwner,
      hostSecret: bookmark.hostSecret,
      ownerFingerprint: bookmark.ownerFingerprint,
      controlMode: bookmark.controlMode,
    ));
    return (adapter: adapter, room: room, endpoint: endpoint);
  }

  static Future<({TogetherMediaItem? updated, String missingRule, String message, bool resolved})> resolveMediaFallback(
    TogetherMediaItem media,
  ) async {
    final res = await RuleLocatorResolver.resolve(media.ruleLocator);
    if (res.status == RuleLocatorStatus.resolved && res.playUrl.isNotEmpty) {
      final item = TogetherMediaItem(
        trackId: media.trackId,
        title: media.title,
        artist: media.artist,
        coverUrl: media.coverUrl,
        duration: media.duration,
        playUrl: res.playUrl,
        mediaKind: media.mediaKind,
        episodeTitle: media.episodeTitle,
        episodeIndex: media.episodeIndex,
        headers: res.headers,
        ruleTitle: media.ruleTitle,
        seriesTitle: media.seriesTitle,
        sourceMode: 'LOCATOR_RESOLVED',
        danmakuQuery: media.danmakuQuery,
        pickedByName: media.pickedByName,
        ruleLocator: media.ruleLocator,
      );
      return (updated: item, missingRule: '', message: res.message, resolved: true);
    }
    return (
      updated: null,
      missingRule: res.status == RuleLocatorStatus.missingRule ? res.ruleName : '',
      message: res.message,
      resolved: false,
    );
  }

  static Future<({TogetherRelaySettings? settings, String? error})> saveRelaySettings({
    required TogetherBookmarkStore store,
    required TogetherRelaySettings current,
    required String rawEndpoint,
    TogetherControlMode? defaultControl,
  }) async {
    final trimmed = rawEndpoint.trim();
    if (trimmed.isNotEmpty && parseSyncPlayEndpoint(trimmed) == null) {
      return (settings: null, error: '节点格式无效，请输入 host:port（如 syncplay.pl:8996）');
    }
    final saved = await store.saveRelaySettings(TogetherRelaySettings(
      customEndpoint: trimmed,
      defaultControlMode: defaultControl ?? current.defaultControlMode,
    ));
    return (settings: saved, error: null);
  }
}
