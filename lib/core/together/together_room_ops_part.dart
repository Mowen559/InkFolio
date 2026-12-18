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
        final created =
            await TogetherRoomPersistentHelper.createPersistentBookmark(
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
        'name': roomName.trim().isEmpty
            ? '${auth.nickname}的${roomType.label}房'
            : roomName.trim(),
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
    final input = inviteCode.trim();
    final trimmed =
        TogetherInviteClipboardParser.extract(input)?.inviteCode ?? input;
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
    final b = _bookmarks
        .where((e) => e.bookmarkId == bookmarkId || e.roomKey == bookmarkId)
        .firstOrNull;
    if (b == null) {
      _fail('未找到对应的固定房间书签');
      return null;
    }
    return b.transportMode == TogetherTransportMode.cloud
        ? joinRoom(b.roomKey)
        : _enterPersistentBookmark(b);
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

  Future<bool> saveRelayEndpoint(String rawEndpoint,
      {TogetherControlMode? defaultControl}) async {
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

  Future<void> leaveRoom() async {
    final room = currentRoom;
    final auth = _auth();
    final oldShareId = _publishedShareId;
    if (oldShareId.isNotEmpty) {
      try {
        await _api.deleteRoomShare(oldShareId, userId: auth.userId);
      } catch (_) {}
    }
    if (_transportMode == TogetherTransportMode.cloud &&
        room != null &&
        auth.userId.isNotEmpty) {
      try {
        await _api.postAction('/api/music/room/leave',
            {'roomId': room.roomId, 'userId': auth.userId});
      } catch (_) {}
    }
    await _resetRoomSession(clearPersistedSession: true);
    if (_transportMode == TogetherTransportMode.cloud ||
        oldShareId.isNotEmpty) {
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
        clearPersistedSession: true,
        closedNotice: _transportMode == TogetherTransportMode.syncplay
            ? '已结束本次聚会（固定书签仍保留）'
            : '房间已解散',
      );
      if (_transportMode == TogetherTransportMode.cloud ||
          oldShareId.isNotEmpty) {
        await listRooms();
      }
      return true;
    } catch (e) {
      return _fail(_formatError(e));
    }
  }

  /// 房主将当前房间发布至「房间共享列表」，供其他用户直接点击加入一起看
  Future<bool> syncActiveMediaToRoom(
      {TogetherActiveRuleMedia? override}) async {
    if (!isHost) {
      return _fail('仅房主可将当前播放同步到房间');
    }
    final media = override ?? _activeRuleMedia;
    if (media == null || media.playUrl.trim().isEmpty) {
      return _fail('当前没有可同步的规则播放媒体');
    }
    if (isLocalRelayUrl(media.playUrl) &&
        !(media.ruleLocator?.isValid ?? false)) {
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
      final ok = await _activeAdapter?.switchMedia(item,
              positionMs: media.positionMs, playing: media.isPlaying) ??
          false;
      if (ok && currentRoom != null) {
        _state.setCurrentMedia(item);
        _state.syncedPositionMs = media.positionMs;
        _state.isPlaying = media.isPlaying;
        _state.playbackSeq += 1;
        _state.lastStateSyncAtMs = DateTime.now().millisecondsSinceEpoch;
        _state.mediaSeq += 1;
        await _bookmarkStore.updateLastMedia(
          roomKey: currentRoom!.roomId,
          mediaTitle: media.seriesTitle?.isNotEmpty == true
              ? media.seriesTitle!
              : media.title,
          episodeTitle: media.episodeTitle ?? '',
          positionMs: media.positionMs,
          locator: media.ruleLocator,
        );
        _bookmarks = await _bookmarkStore.loadBookmarks();
        _notify();
      }
      return ok;
    }
    return _postHostAndRefresh(
        '/api/music/room/${currentRoom!.roomId}/switch-media',
        {'operatorUserId': _auth().userId, ...payload});
  }

  Future<bool> switchMediaPayload(Map<String, dynamic> payload) async {
    if (!isHost) {
      return _fail('仅房主可切换房间播放内容');
    }
    final url = '${payload['playUrl'] ?? ''}'.trim();
    if (url.isEmpty || isLocalRelayUrl(url)) {
      return _fail('媒体直链无效或为本地回环地址，无法共享给其他成员');
    }
    final cleanHeaders = payload['headers'] is Map
        ? sanitizeSharedHeaders(payload['headers'] as Map)
        : const <String, String>{};
    if (_transportMode == TogetherTransportMode.syncplay) {
      final item = TogetherMediaItem.fromJson({
        ...payload,
        'headers': cleanHeaders,
        'pickedByName': _auth().nickname
      });
      final ok = await _activeAdapter?.switchMedia(item,
              positionMs: _state.syncedPositionMs, playing: _state.isPlaying) ??
          false;
      if (ok) {
        _state.setCurrentMedia(item);
        _state.mediaSeq += 1;
        _notify();
      }
      return ok;
    }
    return _postHostAndRefresh(
        '/api/music/room/${currentRoom!.roomId}/switch-media', {
      ...payload,
      'headers': cleanHeaders,
      'operatorUserId': _auth().userId,
    });
  }

  Future<bool> hostPlayback(
      {required String action, int? positionMs, bool? playing}) async {
    final allowCoControl = _transportMode == TogetherTransportMode.syncplay &&
        _controlMode == TogetherControlMode.coControl &&
        (action == 'PAUSE' || action == 'PLAY' || action == 'SEEK');
    if (!isHost && !allowCoControl) return _fail('仅房主可控制播放进度与启停');
    final pos = positionMs ?? _state.syncedPositionMs;
    final playFlag =
        playing ?? (action == 'PLAY' || action == 'RESUME' || _state.isPlaying);
    return await _activeAdapter?.publishPlayback(
            action: action, positionMs: pos, playing: playFlag, force: true) ??
        false;
  }

  Future<bool> nextTrack() => _cloudHostPost(
      (rid, uid) => ('/api/music/room/$rid/next', {'operatorUserId': uid}));

  Future<bool> jumpToTrack(String trackId) => _cloudHostPost((rid, uid) => (
        '/api/music/room/$rid/jump',
        {'operatorUserId': uid, 'trackId': trackId}
      ));

  Future<bool> sendChat(String content) async {
    final text = content.trim();
    if (!isInRoom || text.isEmpty) return false;
    try {
      final ok = await _activeAdapter?.sendChat(text) ?? false;
      if (ok && _transportMode == TogetherTransportMode.syncplay) {
        final now = DateTime.now();
        _state.applyTransportEvent(
          TogetherChatReceivedEvent(TogetherChatMessage(
            id: 'local_${now.microsecondsSinceEpoch}',
            userId: _auth().nickname,
            nickname: _auth().nickname,
            content: text,
            timestamp: now.millisecondsSinceEpoch.toString(),
            isOwner: isHost,
          )),
          now.millisecondsSinceEpoch,
        );
        _notify();
      }
      return ok;
    } catch (e) {
      return _fail(_formatError(e));
    }
  }

  Future<bool> tryResolveCurrentMediaViaRuleLocator(
      {String? errorText, bool userTriggered = false}) async {
    final media = _state.currentMedia;
    if (media == null || _locatorResolving) return false;
    final key = '${media.trackId}::${media.playUrl ?? ''}';
    if (!userTriggered && _locatorAttemptedMediaKey == key) return false;
    _locatorAttemptedMediaKey = key;
    _locatorResolving = true;
    _missingRuleName = '';
    _notify();
    try {
      final res =
          await TogetherRoomPersistentHelper.resolveMediaFallback(media);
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
  Future<TogetherRoomInfo?> ensureDefaultRoomAndSync(
      {TogetherRoomType? preferredType}) async {
    final active = _activeRuleMedia;
    final effectiveType = preferredType ??
        (active?.mediaKind.toUpperCase() == 'VIDEO'
            ? TogetherRoomType.video
            : TogetherRoomType.audio);
    if (isInRoom) {
      if (isHost &&
          active != null &&
          !_matchesActiveMedia(currentMedia, active) &&
          (!isLocalRelayUrl(active.playUrl) ||
              (active.ruleLocator?.isValid ?? false))) {
        await syncActiveMediaToRoom();
      }
      return currentRoom;
    }
    await ensureBookmarksLoaded();
    final existing = _bookmarks
        .where((b) =>
            b.isHostOwner && b.transportMode == TogetherTransportMode.syncplay)
        .firstOrNull;
    final room = existing != null
        ? await _enterPersistentBookmark(existing)
        : await createRoom(
            roomName: '${_auth().nickname}的${effectiveType.label}房',
            roomType: effectiveType,
            persistent: true,
            controlMode: _relaySettings.defaultControlMode,
          );
    if (room != null &&
        isHost &&
        active != null &&
        (!isLocalRelayUrl(active.playUrl) ||
            (active.ruleLocator?.isValid ?? false))) {
      await syncActiveMediaToRoom();
    }
    return room;
  }

  Future<bool> kickMember(String targetNameOrId) async {
    if (!isHost) {
      return _fail('仅房主可移出成员');
    }
    final clean = targetNameOrId.trim();
    if (clean.isEmpty || clean == _auth().nickname || clean == _auth().userId) {
      return false;
    }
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

bool _matchesActiveMedia(
    TogetherMediaItem? current, TogetherActiveRuleMedia active) {
  if (current == null ||
      current.mediaKind.toUpperCase() != active.mediaKind.toUpperCase()) {
    return false;
  }
  final currentUrl = current.playUrl?.trim() ?? '';
  final activeUrl = active.playUrl.trim();
  if (currentUrl.isNotEmpty && activeUrl.isNotEmpty) {
    return currentUrl == activeUrl;
  }
  return current.title == active.title &&
      current.episodeIndex == active.episodeIndex;
}
