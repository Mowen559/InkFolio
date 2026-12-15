part of 'together_room_service.dart';

extension TogetherRoomOpsExtension on TogetherRoomService {
  Future<TogetherRoomInfo?> createRoom({
    required String roomName,
    TogetherRoomType roomType = TogetherRoomType.audio,
    Map<String, dynamic>? initialTrack,
    bool persistent = false,
    TogetherControlMode controlMode = TogetherControlMode.hostOnly,
  }) async {
    await ensureBookmarksLoaded();
    if (persistent) {
      return _runAsyncEntry(() async {
        final created = await TogetherRoomPersistentHelper.createPersistentBookmark(
          store: _bookmarkStore,
          relaySettings: _relaySettings,
          auth: _auth(),
          roomName: roomName,
          roomType: roomType,
          controlMode: controlMode,
        );
        _bookmarks = created.bookmarks;
        return _enterPersistentBookmark(created.bookmark);
      });
    }
    return _runCloudEntry(
      unauthMsg: '请先登录后再创建公开大厅房间（固定私人房无需登录）',
      request: (auth) => _api.createRoom({
        'userId': auth.userId,
        'nickname': auth.nickname,
        'avatar': auth.avatar,
        'name': roomName.trim().isEmpty ? '${auth.nickname}的${roomType.label}房' : roomName.trim(),
        'roomType': roomType.apiValue,
        if (initialTrack != null) 'track': initialTrack,
      }),
      refreshListAfter: true,
    );
  }

  Future<TogetherRoomInfo?> joinRoom(String roomId) => _runCloudEntry(
        unauthMsg: '请先登录后再加入大厅房间',
        request: (auth) => _api.joinRoom({
          'roomId': roomId,
          'userId': auth.userId,
          'nickname': auth.nickname,
          'avatar': auth.avatar,
        }),
      );

  /// 统一口令加房入口：自动识别 DCPARTY1. 永久加密口令与 6 位云端短码
  Future<TogetherRoomInfo?> joinByInvite(String inviteCode) async {
    await ensureBookmarksLoaded();
    final trimmed = inviteCode.trim();
    if (isDcPartyInvite(trimmed)) {
      final res = await TogetherRoomPersistentHelper.upsertFromInviteToken(
        store: _bookmarkStore,
        existingList: _bookmarks,
        rawToken: trimmed,
      );
      if (res.bookmark == null) {
        _fail(res.error ?? '永久房间口令无效');
        return null;
      }
      _bookmarks = res.bookmarks;
      return _enterPersistentBookmark(res.bookmark!);
    }
    return _runCloudEntry(
      unauthMsg: '请先登录后再加入房间',
      request: (auth) => _api.joinByInvite({
        'code': trimmed.toUpperCase(),
        'userId': auth.userId,
        'nickname': auth.nickname,
        'avatar': auth.avatar,
      }),
    );
  }

  Future<TogetherRoomInfo?> enterBookmark(String bookmarkId) async {
    await ensureBookmarksLoaded();
    final b = _bookmarks.where((e) => e.bookmarkId == bookmarkId || e.roomKey == bookmarkId).firstOrNull;
    if (b == null) {
      _fail('未找到对应的固定房间书签');
      return null;
    }
    return b.transportMode == TogetherTransportMode.cloud ? joinRoom(b.roomKey) : _enterPersistentBookmark(b);
  }

  Future<void> deleteBookmark(String bookmarkId) async {
    _bookmarks = await _bookmarkStore.deleteBookmark(bookmarkId);
    _notify();
  }

  Future<void> togglePinBookmark(String bookmarkId) async {
    _bookmarks = await _bookmarkStore.togglePinned(bookmarkId);
    _notify();
  }

  Future<void> renameBookmark(String bookmarkId, String newName) async {
    _bookmarks = await _bookmarkStore.renameBookmark(bookmarkId, newName);
    _notify();
  }

  Future<bool> saveRelayEndpoint(String rawEndpoint, {TogetherControlMode? defaultControl}) async {
    await ensureBookmarksLoaded();
    final res = await TogetherRoomPersistentHelper.saveRelaySettings(
      store: _bookmarkStore,
      current: _relaySettings,
      rawEndpoint: rawEndpoint,
      defaultControl: defaultControl,
    );
    if (res.settings == null) return _fail(res.error ?? '保存失败');
    _relaySettings = res.settings!;
    _notify();
    return true;
  }

  Future<String?> createInviteCode() async {
    final room = currentRoom;
    if (room == null) return null;
    if (_transportMode == TogetherTransportMode.syncplay && (room.inviteCode?.isNotEmpty == true)) {
      return room.inviteCode;
    }
    try {
      final code = await _api.createInviteCode(room.roomId);
      if (code != null && code.isNotEmpty) {
        _state.currentRoom = TogetherRoomInfo(
          roomId: room.roomId, roomName: room.roomName, ownerId: room.ownerId, ownerName: room.ownerName,
          roomType: room.roomType, controlPolicy: room.controlPolicy, memberCount: room.memberCount,
          maxMembers: room.maxMembers, status: room.status, currentTrack: room.currentTrack, inviteCode: code,
        );
        _notify();
        return code;
      }
    } catch (e) {
      _fail('$e');
    }
    return null;
  }

  Future<void> leaveRoom() async {
    final room = currentRoom;
    final auth = _auth();
    final oldShareId = _publishedShareId;
    if (oldShareId.isNotEmpty) {
      try {
        await _api.deleteRoomShare(oldShareId, userId: auth.userId);
      } catch (_) {}
    }
    if (_transportMode == TogetherTransportMode.cloud && room != null && auth.userId.isNotEmpty) {
      try {
        await _api.postAction('/api/music/room/leave', {'roomId': room.roomId, 'userId': auth.userId});
      } catch (_) {}
    }
    await _resetRoomSession();
    if (_transportMode == TogetherTransportMode.cloud || oldShareId.isNotEmpty) {
      await listRooms();
    }
  }

  Future<bool> closeRoom() async {
    if (!isHost) return _fail('仅房主可解散当前会话');
    try {
      final oldShareId = _publishedShareId;
      if (oldShareId.isNotEmpty) {
        try {
          await _api.deleteRoomShare(oldShareId, userId: _auth().userId);
        } catch (_) {}
      }
      await _activeAdapter?.closeRoom();
      await _resetRoomSession(
        closedNotice: _transportMode == TogetherTransportMode.syncplay ? '已结束本次聚会（固定书签仍保留）' : '房间已解散',
      );
      if (_transportMode == TogetherTransportMode.cloud || oldShareId.isNotEmpty) {
        await listRooms();
      }
      return true;
    } catch (e) {
      return _fail(_formatError(e));
    }
  }

  /// 房主将当前房间发布至「房间共享列表」，供其他用户直接点击加入一起看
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
        'memberCount': members.isNotEmpty ? members.length : (currentRoom!.memberCount > 0 ? currentRoom!.memberCount : 1),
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
    final code = (room.inviteCode?.isNotEmpty == true) ? room.inviteCode! : (await createInviteCode() ?? '');
    if (code.isEmpty) return null;
    final media = currentMedia?.title.trim() ?? _activeRuleMedia?.title.trim() ?? '';
    final mediaPart = media.isNotEmpty ? '，正在观看《$media》' : '';
    return '【墨海云笈 · ${room.roomType.label}】${room.ownerName} 邀请你加入「${room.roomName}」$mediaPart，打开「一起听·看 → 口令加房」粘贴加入：$code';
  }

  Future<bool> syncActiveMediaToRoom({TogetherActiveRuleMedia? override}) async {
    if (!isHost) return _fail('仅房主可将当前播放同步到房间');
    final media = override ?? _activeRuleMedia;
    if (media == null || media.playUrl.trim().isEmpty) return _fail('当前没有可同步的规则播放媒体');
    if (isLocalRelayUrl(media.playUrl) && !(media.ruleLocator?.isValid ?? false)) {
      return _fail('本地代理地址不可直享，请先等待解析出上游直链或公网链接');
    }
    final payload = media.toSwitchPayload();
    final item = TogetherMediaItem.fromJson({
      ...payload,
      'trackId': '${media.title}_${media.episodeIndex ?? 0}',
      if (isLocalRelayUrl(media.playUrl)) 'playUrl': '',
      'pickedByName': _auth().nickname,
    });
    if (_transportMode == TogetherTransportMode.syncplay) {
      final ok = await _activeAdapter?.switchMedia(item, positionMs: media.positionMs, playing: media.isPlaying) ?? false;
      if (ok && currentRoom != null) {
        _state.currentMedia = item;
        _state.mediaSeq += 1;
        await _bookmarkStore.updateLastMedia(
          roomKey: currentRoom!.roomId,
          mediaTitle: media.seriesTitle?.isNotEmpty == true ? media.seriesTitle! : media.title,
          episodeTitle: media.episodeTitle ?? '',
          positionMs: media.positionMs,
          locator: media.ruleLocator,
        );
        _bookmarks = await _bookmarkStore.loadBookmarks();
        _notify();
      }
      return ok;
    }
    return _postHostAndRefresh('/api/music/room/${currentRoom!.roomId}/switch-media', {'operatorUserId': _auth().userId, ...payload});
  }

  Future<bool> switchMediaPayload(Map<String, dynamic> payload) async {
    if (!isHost) return _fail('仅房主可切换房间播放内容');
    final url = '${payload['playUrl'] ?? ''}'.trim();
    if (url.isEmpty || isLocalRelayUrl(url)) return _fail('媒体直链无效或为本地回环地址，无法共享给其他成员');
    final cleanHeaders = payload['headers'] is Map ? sanitizeSharedHeaders(payload['headers'] as Map) : const <String, String>{};
    if (_transportMode == TogetherTransportMode.syncplay) {
      final item = TogetherMediaItem.fromJson({...payload, 'headers': cleanHeaders, 'pickedByName': _auth().nickname});
      return await _activeAdapter?.switchMedia(item, positionMs: _state.syncedPositionMs, playing: _state.isPlaying) ?? false;
    }
    return _postHostAndRefresh('/api/music/room/${currentRoom!.roomId}/switch-media', {
      ...payload,
      'headers': cleanHeaders,
      'operatorUserId': _auth().userId,
    });
  }

  Future<bool> hostPlayback({required String action, int? positionMs, bool? playing}) async {
    final allowCoControl = _transportMode == TogetherTransportMode.syncplay &&
        _controlMode == TogetherControlMode.coControl &&
        (action == 'PAUSE' || action == 'PLAY' || action == 'SEEK');
    if (!isHost && !allowCoControl) return _fail('仅房主可控制播放进度与启停');
    final pos = positionMs ?? _state.syncedPositionMs;
    final playFlag = playing ?? (action == 'PLAY' || action == 'RESUME' || _state.isPlaying);
    return await _activeAdapter?.publishPlayback(action: action, positionMs: pos, playing: playFlag, force: true) ?? false;
  }

  Future<bool> nextTrack() => _cloudHostPost((rid, uid) => ('/api/music/room/$rid/next', {'operatorUserId': uid}));

  Future<bool> jumpToTrack(String trackId) =>
      _cloudHostPost((rid, uid) => ('/api/music/room/$rid/jump', {'operatorUserId': uid, 'trackId': trackId}));

  Future<bool> sendChat(String content) async {
    final text = content.trim();
    if (!isInRoom || text.isEmpty) return false;
    try {
      final ok = await _activeAdapter?.sendChat(text) ?? false;
      if (ok && _transportMode == TogetherTransportMode.syncplay) {
        _state.applyTransportEvent(
          TogetherChatReceivedEvent(TogetherChatMessage(
            id: 'local_${DateTime.now().microsecondsSinceEpoch}',
            userId: _auth().nickname,
            nickname: _auth().nickname,
            content: text,
            isOwner: isHost,
          )),
          DateTime.now().millisecondsSinceEpoch,
        );
        _notify();
      }
      return ok;
    } catch (e) {
      return _fail(_formatError(e));
    }
  }

  Future<bool> tryResolveCurrentMediaViaRuleLocator({String? errorText, bool userTriggered = false}) async {
    final media = _state.currentMedia;
    if (media == null || _locatorResolving) return false;
    final key = '${media.trackId}::${media.playUrl ?? ''}';
    if (!userTriggered && _locatorAttemptedMediaKey == key) return false;
    _locatorAttemptedMediaKey = key;
    _locatorResolving = true;
    _missingRuleName = '';
    _notify();
    try {
      final res = await TogetherRoomPersistentHelper.resolveMediaFallback(media);
      if (res.resolved && res.updated != null) {
        _state.currentMedia = res.updated;
        _state.mediaSeq += 1;
      }
      _missingRuleName = res.missingRule;
      _lastError = res.message;
      return res.resolved;
    } finally {
      _locatorResolving = false;
      _notify();
    }
  }

  /// 一键默认进入/自动创建 4 人私人房，并自动同步当前正在播放的音视频，免去手动填表创建
  Future<TogetherRoomInfo?> ensureDefaultRoomAndSync({TogetherRoomType? preferredType}) async {
    final active = _activeRuleMedia;
    final effectiveType = preferredType ??
        (active?.mediaKind.toUpperCase() == 'VIDEO' ? TogetherRoomType.video : TogetherRoomType.audio);
    if (isInRoom) {
      if (isHost && active != null && currentMedia == null &&
          (!isLocalRelayUrl(active.playUrl) || (active.ruleLocator?.isValid ?? false))) {
        await syncActiveMediaToRoom();
      }
      return currentRoom;
    }
    await ensureBookmarksLoaded();
    final existing = _bookmarks
        .where((b) =>
            b.isHostOwner &&
            b.transportMode == TogetherTransportMode.syncplay &&
            b.roomType == effectiveType)
        .firstOrNull;
    final room = existing != null
        ? await _enterPersistentBookmark(existing)
        : await createRoom(
            roomName: '${_auth().nickname}的${effectiveType.label}房',
            roomType: effectiveType,
            persistent: true,
            controlMode: TogetherControlMode.hostOnly,
          );
    if (room != null && isHost && active != null &&
        (!isLocalRelayUrl(active.playUrl) || (active.ruleLocator?.isValid ?? false))) {
      await syncActiveMediaToRoom();
    }
    return room;
  }

  Future<bool> kickMember(String targetNameOrId) async {
    if (!isHost) return _fail('仅房主可移出成员');
    final clean = targetNameOrId.trim();
    if (clean.isEmpty || clean == _auth().nickname || clean == _auth().userId) return false;
    final ok = await _activeAdapter?.kickMember(clean) ?? false;
    if (ok) _notify();
    return ok;
  }

  void toggleControlMode() {
    if (!isHost) return;
    _controlMode = _controlMode == TogetherControlMode.hostOnly
        ? TogetherControlMode.coControl
        : TogetherControlMode.hostOnly;
    _notify();
  }
}
