import 'together_models.dart';
import 'together_transport.dart';

class TogetherRoomStateModel {
  TogetherRoomInfo? currentRoom;
  List<TogetherMember> members = const [];
  List<TogetherMediaItem> queue = const [];
  List<TogetherChatMessage> chatMessages = const [];
  TogetherMediaItem? currentMedia;

  int syncedPositionMs = 0;
  int lastStateSyncAtMs = 0;
  bool isPlaying = false;
  int mediaSeq = 0;
  int playbackSeq = 0;
  int chatSeq = 0;
  String? closedNotice;
  final Map<String, int> _recentLocalChatAtMs = <String, int>{};

  void reset({String? closedReason}) {
    currentRoom = null;
    members = const [];
    queue = const [];
    chatMessages = const [];
    currentMedia = null;
    syncedPositionMs = 0;
    lastStateSyncAtMs = 0;
    isPlaying = false;
    mediaSeq = 0;
    playbackSeq = 0;
    chatSeq = 0;
    _recentLocalChatAtMs.clear();
    if (closedReason != null) closedNotice = closedReason;
  }

  bool appendDedupedChatMessage(TogetherChatMessage msg, int nowMs) {
    final trimmed = msg.content.trim();
    if (trimmed.isEmpty) return false;
    if (msg.id.isNotEmpty && chatMessages.any((m) => m.id == msg.id)) {
      return false;
    }
    _recentLocalChatAtMs.removeWhere((_, ts) => (nowMs - ts).abs() > 5000);
    final nickKey = '${msg.nickname}::$trimmed';
    final uidKey = '${msg.userId}::$trimmed';
    if (msg.id.startsWith('local_')) {
      if (msg.nickname.isNotEmpty) _recentLocalChatAtMs[nickKey] = nowMs;
      if (msg.userId.isNotEmpty) _recentLocalChatAtMs[uidKey] = nowMs;
    } else {
      final matchedTs =
          _recentLocalChatAtMs[nickKey] ?? _recentLocalChatAtMs[uidKey];
      if (matchedTs != null && (nowMs - matchedTs).abs() <= 3000) {
        _recentLocalChatAtMs.remove(nickKey);
        _recentLocalChatAtMs.remove(uidKey);
        return false;
      }
    }
    chatMessages = [...chatMessages, msg];
    if (chatMessages.length > 120) {
      chatMessages = chatMessages.sublist(chatMessages.length - 120);
    }
    chatSeq += 1;
    return true;
  }

  void setCurrentMedia(TogetherMediaItem? media) {
    currentMedia = media;
    final room = currentRoom;
    if (room == null || media == null) return;
    currentRoom = TogetherRoomInfo(
      roomId: room.roomId,
      roomName: room.roomName,
      ownerId: room.ownerId,
      ownerName: room.ownerName,
      roomType: TogetherRoomType.parse(media.mediaKind),
      controlPolicy: room.controlPolicy,
      memberCount: room.memberCount,
      maxMembers: room.maxMembers,
      status: room.status,
      currentTrack: media,
      inviteCode: room.inviteCode,
    );
  }

  void applyStatePayload(Map<String, dynamic> data, int nowMs) {
    final roomMap = data['room'];
    if (roomMap is Map) {
      currentRoom = TogetherRoomInfo.fromJson({
        ...Map<String, dynamic>.from(roomMap),
        if (data['memberCount'] != null) 'memberCount': data['memberCount'],
      });
    }
    final ownerId = currentRoom?.ownerId ?? '';

    if (data['members'] is List) {
      members = (data['members'] as List)
          .whereType<Map>()
          .map((m) => TogetherMember.fromJson(Map<String, dynamic>.from(m)))
          .toList();
    }
    if (data['queue'] is List) {
      queue = (data['queue'] as List)
          .whereType<Map>()
          .map((q) => TogetherMediaItem.fromJson(Map<String, dynamic>.from(q)))
          .toList();
    }
    if (data['chatMessages'] is List) {
      final nextChats = (data['chatMessages'] as List)
          .whereType<Map>()
          .map((c) => TogetherChatMessage.fromJson(Map<String, dynamic>.from(c),
              ownerId: ownerId))
          .toList();
      if (nextChats.length != chatMessages.length) chatSeq += 1;
      chatMessages = nextChats.length > 120
          ? nextChats.sublist(nextChats.length - 120)
          : nextChats;
    }

    final prevKey =
        '${currentMedia?.trackId ?? ''}::${currentMedia?.playUrl ?? ''}';
    final nextTrack = data['currentTrack'] is Map
        ? TogetherMediaItem.fromJson(
            Map<String, dynamic>.from(data['currentTrack'] as Map))
        : currentRoom?.currentTrack;
    final nextKey = '${nextTrack?.trackId ?? ''}::${nextTrack?.playUrl ?? ''}';
    final incomingMediaSeq = (data['mediaSeq'] as num?)?.toInt() ?? mediaSeq;
    if (incomingMediaSeq > mediaSeq ||
        (nextTrack != null && nextKey != prevKey)) {
      setCurrentMedia(nextTrack);
      mediaSeq =
          incomingMediaSeq > mediaSeq ? incomingMediaSeq : (mediaSeq + 1);
    } else if (nextTrack != null) {
      setCurrentMedia(nextTrack);
    }

    final nextPos =
        (data['currentPosition'] as num?)?.toInt() ?? syncedPositionMs;
    final nextPlaying = data['isPlaying'] == true;
    final incomingPbSeq = (data['playbackSeq'] as num?)?.toInt() ?? playbackSeq;
    if (incomingPbSeq > playbackSeq ||
        nextPlaying != isPlaying ||
        (nextPos - syncedPositionMs).abs() >= 1500) {
      playbackSeq =
          incomingPbSeq > playbackSeq ? incomingPbSeq : (playbackSeq + 1);
    }
    syncedPositionMs = nextPos;
    isPlaying = nextPlaying;
    lastStateSyncAtMs = nowMs;
  }

  /// 返回 true 表示房间已关闭需要清理后台连接
  bool applyStompEvent(
      String destination, Map<String, dynamic> msg, int nowMs) {
    final room = currentRoom;
    if (room == null) return false;
    if (destination.endsWith('/playback')) {
      final type = '${msg['type'] ?? ''}'.toUpperCase();
      if (type == 'ROOM_CLOSED') {
        closedNotice = msg['reason']?.toString() ?? '房主已解散房间';
        return true;
      }
      if (type == 'MEDIA_SWITCHED' || type == 'TRACK_CHANGED') {
        final trackRaw = msg['track'] ?? msg['currentTrack'];
        if (trackRaw is Map) {
          setCurrentMedia(
              TogetherMediaItem.fromJson(Map<String, dynamic>.from(trackRaw)));
        }
        final incomingSeq =
            (msg['mediaSeq'] as num?)?.toInt() ?? (mediaSeq + 1);
        mediaSeq = incomingSeq > mediaSeq ? incomingSeq : (mediaSeq + 1);
        syncedPositionMs = (msg['position'] as num?)?.toInt() ?? 0;
        isPlaying = msg['playing'] == true || msg['isPlaying'] == true;
        playbackSeq += 1;
        lastStateSyncAtMs = nowMs;
        return false;
      }
      if (msg['position'] is num)
        syncedPositionMs = (msg['position'] as num).toInt();
      if (msg.containsKey('playing') || msg.containsKey('isPlaying')) {
        isPlaying = msg['playing'] == true || msg['isPlaying'] == true;
      }
      playbackSeq += 1;
      lastStateSyncAtMs = nowMs;
    } else if (destination.endsWith('/queue')) {
      if (msg['queue'] is List) {
        queue = (msg['queue'] as List)
            .whereType<Map>()
            .map(
                (q) => TogetherMediaItem.fromJson(Map<String, dynamic>.from(q)))
            .toList();
      }
      if (msg['currentTrack'] is Map) {
        final nextTrack = TogetherMediaItem.fromJson(
            Map<String, dynamic>.from(msg['currentTrack'] as Map));
        if (nextTrack.trackId != currentMedia?.trackId ||
            nextTrack.playUrl != currentMedia?.playUrl) {
          mediaSeq += 1;
        }
        setCurrentMedia(nextTrack);
        playbackSeq += 1;
      }
    } else if (destination.endsWith('/members')) {
      if (msg['members'] is List) {
        members = (msg['members'] as List)
            .whereType<Map>()
            .map((m) => TogetherMember.fromJson(Map<String, dynamic>.from(m)))
            .toList();
      }
      currentRoom = TogetherRoomInfo(
        roomId: room.roomId,
        roomName: room.roomName,
        ownerId: msg['ownerId']?.toString() ?? room.ownerId,
        ownerName: msg['ownerName']?.toString() ?? room.ownerName,
        roomType: room.roomType,
        controlPolicy: room.controlPolicy,
        memberCount: (msg['memberCount'] as num?)?.toInt() ?? members.length,
        maxMembers: room.maxMembers,
        status: room.status,
        currentTrack: currentMedia ?? room.currentTrack,
        inviteCode: room.inviteCode,
      );
    } else if (destination.endsWith('/chat')) {
      final chat = TogetherChatMessage.fromJson(msg, ownerId: room.ownerId);
      appendDedupedChatMessage(chat, nowMs);
    }
    return false;
  }

  void applyTransportEvent(TogetherTransportEvent evt, int nowMs) {
    if (evt is TogetherStateSyncEvent) {
      if (evt.doSeek ||
          evt.isPlaying != isPlaying ||
          (evt.positionMs - syncedPositionMs).abs() >= 1500) {
        playbackSeq += 1;
      }
      syncedPositionMs = evt.positionMs;
      isPlaying = evt.isPlaying;
      lastStateSyncAtMs = nowMs;
    } else if (evt is TogetherMediaSwitchedEvent) {
      setCurrentMedia(evt.media);
      mediaSeq += 1;
      playbackSeq += 1;
      lastStateSyncAtMs = nowMs;
    } else if (evt is TogetherMembersUpdatedEvent) {
      members = evt.members;
      if (currentRoom != null) {
        currentRoom = TogetherRoomInfo(
          roomId: currentRoom!.roomId,
          roomName: currentRoom!.roomName,
          ownerId: currentRoom!.ownerId,
          ownerName: evt.ownerName?.isNotEmpty == true
              ? evt.ownerName!
              : currentRoom!.ownerName,
          roomType: currentRoom!.roomType,
          controlPolicy: currentRoom!.controlPolicy,
          memberCount: members.length,
          maxMembers: currentRoom!.maxMembers,
          status: currentRoom!.status,
          currentTrack: currentMedia ?? currentRoom!.currentTrack,
          inviteCode: currentRoom!.inviteCode,
        );
      }
    } else if (evt is TogetherChatReceivedEvent) {
      appendDedupedChatMessage(evt.message, nowMs);
    }
  }
}
