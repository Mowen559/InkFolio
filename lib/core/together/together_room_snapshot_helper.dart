import 'together_bookmark_store.dart';
import 'together_models.dart';
import 'together_room_state_reducer.dart';
import 'together_transport.dart';

/// 组装暴露给外部 DSL 页面（${room.*}）的中立状态快照
Map<String, dynamic> buildTogetherDslSnapshot({
  required bool isInRoom,
  required bool isHost,
  required bool isMemberReadOnly,
  required bool wsConnected,
  required bool followHost,
  required bool loading,
  required TogetherRoomInfo? room,
  required TogetherRoomStateModel state,
  required TogetherActiveRuleMedia? activeMedia,
  required List<TogetherRoomInfo> rooms,
  required List<TogetherRoomShareItem> roomShares,
  required bool isCurrentRoomShared,
  required List<TogetherRoomBookmark> bookmarks,
  required TogetherRelaySettings relaySettings,
  required TogetherTransportMode transportMode,
  required TogetherControlMode controlMode,
  required String activeEndpoint,
  required String? lastError,
  required String missingRuleName,
  required bool canRetryRuleLocator,
  required bool locatorResolving,
}) {
  final canSync = isHost &&
      activeMedia != null &&
      activeMedia.playUrl.isNotEmpty &&
      (!isLocalRelayUrl(activeMedia.playUrl) ||
          (activeMedia.ruleLocator?.isValid ?? false));

  final effectiveCount = isInRoom
      ? (state.members.isNotEmpty
          ? state.members.length
          : ((room?.memberCount ?? 0) > 0 ? room!.memberCount : 1))
      : 0;
  final rawMax = room?.maxMembers ?? 4;
  final effectiveMax = rawMax > 0 ? (rawMax > 4 ? 4 : rawMax) : 4;

  return {
    'inRoom': isInRoom,
    'isInRoom': isInRoom,
    'isHost': isHost,
    'isMemberReadOnly': isMemberReadOnly,
    'canLeave': isInRoom,
    'canClose': isHost,
    'wsConnected': wsConnected,
    'followHost': followHost,
    'loading': loading,
    'roomId': room?.roomId ?? '',
    'roomName': room?.roomName ?? '',
    'roomType': room?.roomType.apiValue ?? 'AUDIO',
    'roomTypeLabel': room?.roomType.label ?? '一起听',
    'transportMode': transportMode.apiValue,
    'transportLabel': transportMode.label,
    'controlPolicy': controlMode.apiValue,
    'controlModeLabel': controlMode.label,
    'defaultControlMode': relaySettings.defaultControlMode.apiValue,
    'defaultControlModeLabel': relaySettings.defaultControlMode.label,
    'isPersistent': transportMode == TogetherTransportMode.syncplay,
    'activeEndpoint': activeEndpoint,
    'customEndpoint': relaySettings.customEndpoint,
    'effectiveEndpoint': relaySettings.effectiveEndpoint,
    'ownerId': room?.ownerId ?? '',
    'ownerName': room?.ownerName ?? '',
    'memberCount': effectiveCount,
    'maxMembers': effectiveMax,
    'isFull': effectiveCount >= effectiveMax,
    'inviteCode': room?.inviteCode ?? '',
    'isPlaying': state.isPlaying,
    'positionMs': state.syncedPositionMs,
    'mediaSeq': state.mediaSeq,
    'playbackSeq': state.playbackSeq,
    'chatSeq': state.chatSeq,
    'closedNotice': state.closedNotice ?? '',
    'lastError': lastError ?? '',
    'missingRuleName': missingRuleName,
    'canRetryRuleLocator': canRetryRuleLocator,
    'locatorResolving': locatorResolving,
    'canSyncActiveMedia': canSync,
    'hasRooms': rooms.isNotEmpty,
    'hasRoomShares': roomShares.isNotEmpty,
    'isCurrentRoomShared': isCurrentRoomShared,
    'isShared': isCurrentRoomShared,
    'canPublishShare': isHost && !isCurrentRoomShared,
    'hasBookmarks': bookmarks.isNotEmpty,
    'activeRuleMedia': activeMedia?.toMap(),
    'currentMedia': state.currentMedia?.toMap(),
    'rooms': rooms.map((e) => e.toMap()).toList(),
    'roomShares': roomShares.map((e) => e.toMap()).toList(),
    'bookmarks': bookmarks.map((e) => e.toPublicMap()).toList(),
    'members': state.members.map((e) => e.toMap()).toList(),
    'queue': state.queue.map((e) => e.toMap()).toList(),
    'chatMessages': state.chatMessages.map((e) => e.toMap()).toList(),
  };
}
