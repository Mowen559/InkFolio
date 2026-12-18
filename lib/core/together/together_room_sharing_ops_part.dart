part of 'together_room_service.dart';

extension TogetherRoomSharingOpsExtension on TogetherRoomService {
  Future<String?> createInviteCode() async {
    final room = currentRoom;
    if (room == null) return null;
    if (_transportMode == TogetherTransportMode.syncplay &&
        (room.inviteCode?.isNotEmpty == true)) {
      return room.inviteCode;
    }
    try {
      final code = await _api.createInviteCode(room.roomId);
      if (code != null && code.isNotEmpty) {
        _state.currentRoom = TogetherRoomInfo(
          roomId: room.roomId,
          roomName: room.roomName,
          ownerId: room.ownerId,
          ownerName: room.ownerName,
          roomType: room.roomType,
          controlPolicy: room.controlPolicy,
          memberCount: room.memberCount,
          maxMembers: room.maxMembers,
          status: room.status,
          currentTrack: room.currentTrack,
          inviteCode: code,
        );
        _notify();
        return code;
      }
    } catch (e) {
      _fail('$e');
    }
    return null;
  }

  Future<bool> publishRoomShare() async {
    if (!isInRoom || !isHost) return _fail('仅房主可将房间发布到共享列表');
    final auth = _auth();
    if (!auth.isLoggedIn || auth.userId.isEmpty) {
      return _fail('发布到共享列表需先登录云端账号（也可直接复制口令发给好友）');
    }
    final invite = (currentRoom?.inviteCode?.isNotEmpty == true)
        ? currentRoom!.inviteCode!
        : (await createInviteCode() ?? '');
    if (invite.isEmpty) return _fail('未获取到有效邀请口令');
    final curMedia = currentMedia ??
        (_activeRuleMedia != null
            ? TogetherMediaItem(
                trackId: 'active',
                title: _activeRuleMedia!.seriesTitle?.isNotEmpty == true
                    ? _activeRuleMedia!.seriesTitle!
                    : _activeRuleMedia!.title,
                ruleTitle: _activeRuleMedia!.ruleTitle,
              )
            : null);
    try {
      final saved = await _api.publishRoomShare({
        if (_publishedShareId.isNotEmpty) 'shareId': _publishedShareId,
        'roomKey': currentRoom!.roomId,
        'roomName': currentRoom!.roomName,
        'roomType': currentRoom!.roomType.apiValue,
        'transportMode': _transportMode.apiValue,
        'controlPolicy': _controlMode.apiValue,
        'ownerId': auth.userId,
        'ownerNickname': auth.nickname,
        'mediaTitle': curMedia?.title ?? '',
        'ruleTitle': curMedia?.ruleTitle ?? '',
        'inviteToken': invite,
        'memberCount': members.isNotEmpty
            ? members.length
            : (currentRoom!.memberCount > 0 ? currentRoom!.memberCount : 1),
        'maxMembers': currentRoom!.maxMembers,
      });
      _publishedShareId = saved?.shareId ?? '';
      _roomShares = await _api.listRoomShares();
      _notify();
      return true;
    } catch (e) {
      return _fail(_formatError(e));
    }
  }

  Future<bool> revokeRoomShare() async {
    final sid = _publishedShareId;
    if (sid.isEmpty) return true;
    try {
      await _api.deleteRoomShare(sid, userId: _auth().userId);
      _publishedShareId = '';
      _roomShares = await _api.listRoomShares();
      _notify();
      return true;
    } catch (e) {
      return _fail(_formatError(e));
    }
  }

  Future<String?> buildInviteShareText() async {
    final room = currentRoom;
    if (room == null) return null;
    final code = (room.inviteCode?.isNotEmpty == true)
        ? room.inviteCode!
        : (await createInviteCode() ?? '');
    if (code.isEmpty) return null;
    final media =
        currentMedia?.title.trim() ?? _activeRuleMedia?.title.trim() ?? '';
    final mediaPart = media.isNotEmpty ? '，正在观看《$media》' : '';
    return '【墨海云笈 · ${room.roomType.label}】${room.ownerName} 邀请你加入「${room.roomName}」$mediaPart，打开「一起听·看 → 口令加房」粘贴加入：$code';
  }
}
