import 'dart:async';
import 'syncplay_ack_tracker.dart';
import 'syncplay_client.dart';
import 'together_models.dart';
import 'together_party_codec.dart';
import 'together_transport.dart';

typedef SyncplayTransportFactory = SyncplayTransport Function(
    String host, int port);

/// 基于 Syncplay 协议的无服务器持久房传输适配器（默认公共池/自定义节点 + 防伪造房主 + 分片传媒）
class SyncplayTransportAdapter implements TogetherTransportAdapter {
  static const int maxRoomMembers = 4;

  SyncplayTransportAdapter({SyncplayTransportFactory? transportFactory})
      : _transportFactory = transportFactory ??
            ((host, port) => SyncplayClient(host: host, port: port));

  final SyncplayTransportFactory _transportFactory;
  final _events = StreamController<TogetherTransportEvent>.broadcast();
  final DcMediaAssembler _assembler = DcMediaAssembler();
  final Set<String> _members = <String>{};
  final List<StreamSubscription> _subs = [];

  SyncplayTransport? _client;
  Timer? _heartbeatTimer;
  TogetherConnectParams? _params;

  bool _connected = false;
  bool _closing = false;
  bool _initialCapChecked = false;
  String _myName = '';
  String _verifiedHostName = '';
  String _lastMediaHash = '';
  int _lastPositionMs = 0;
  bool _lastPlaying = false;
  TogetherMediaItem? _lastMedia;
  DateTime _lastPublishAt = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  TogetherTransportMode get mode => TogetherTransportMode.syncplay;

  @override
  bool get isConnected => _connected;

  @override
  Stream<TogetherTransportEvent> get events => _events.stream;

  @override
  Future<void> connect(TogetherConnectParams params) async {
    await disconnect();
    _closing = false;
    _initialCapChecked = false;
    _params = params;
    _assembler.reset();
    _members.clear();
    _lastMedia = null;
    _lastMediaHash = '';
    _lastPositionMs = 0;
    _lastPlaying = false;
    _verifiedHostName = params.isHost ? params.nickname : '';

    final rawEndpoint = params.endpoint.trim().isNotEmpty
        ? params.endpoint.trim()
        : defaultSyncPlayEndpoint;
    final parsed = parseSyncPlayEndpoint(rawEndpoint) ??
        parseSyncPlayEndpoint(defaultSyncPlayEndpoint)!;
    final client = _transportFactory(parsed.host, parsed.port);
    _client = client;

    _bindStreams(client);
    await client.connect(enableTls: parsed.isOfficial);
    await client.joinRoom(room: params.room.roomId, username: params.nickname);
    _myName = client.assignedUsername ?? params.nickname;
    if (params.isHost) _verifiedHostName = _myName;
    _members.add(_myName);
    _connected = true;
    _emit(const TogetherConnectionChangedEvent(true));
    _emitMembers();

    if (params.isHost && params.hostSecret.isNotEmpty) {
      final proof = createHostClaimProof(params.hostSecret, params.room.roomId);
      await client.sendChat('${dcControlPrefix}host:$proof');
    }
    _startHeartbeat();
  }

  void _bindStreams(SyncplayTransport client) {
    _subs.add(client.rosterEvents.listen((roster) {
      if (!_initialCapChecked) {
        _initialCapChecked = true;
        if (!(_params?.isHost ?? false) && roster.length > maxRoomMembers) {
          const msg = '房间人数已满（最多 $maxRoomMembers 人）';
          _emit(const TogetherTransportNoticeEvent(msg, isError: true));
          _emit(const TogetherTransportClosedEvent(msg));
          unawaited(disconnect());
          return;
        }
      }
      final hasNewPeer =
          roster.any((name) => name != _myName && !_members.contains(name));
      _members
        ..clear()
        ..addAll(roster);
      if (_myName.isNotEmpty) _members.add(_myName);
      _emitMembers();
      if (hasNewPeer && (_params?.isHost ?? false)) _resendCurrentState();
    }));
    _subs.add(client.roomEvents.listen(_onRoomEvent));
    _subs.add(client.stateEvents.listen(_onRemoteState));
    _subs.add(client.chatEvents.listen(_onChatMessage));
    _subs.add(client.errors.listen((err) {
      if (!_closing) _emit(TogetherTransportNoticeEvent(err, isError: true));
    }));
  }

  void _onRoomEvent(SyncplayRoomEvent evt) {
    if (evt.kind == SyncplayRoomEventKind.userJoined &&
        evt.username.isNotEmpty) {
      final wasAdded = _members.add(evt.username);
      if (wasAdded) _emitMembers();
      if ((_params?.isHost ?? false) && _params!.hostSecret.isNotEmpty) {
        final proof =
            createHostClaimProof(_params!.hostSecret, _params!.room.roomId);
        unawaited(_client?.sendChat('${dcControlPrefix}host:$proof'));
      }
      if (wasAdded && evt.username != _myName && (_params?.isHost ?? false)) {
        _resendCurrentState();
      }
      return;
    }
    if (evt.kind == SyncplayRoomEventKind.userLeft && evt.username.isNotEmpty) {
      if (evt.username == _myName) {
        _emit(const TogetherTransportClosedEvent('已被中继服务器移出房间'));
        unawaited(disconnect());
        return;
      }
      _members.remove(evt.username);
      _emitMembers();
      if (_verifiedHostName.isNotEmpty &&
          evt.username == _verifiedHostName &&
          !(_params?.isHost ?? false)) {
        _emit(const TogetherChatReceivedEvent(TogetherChatMessage(
          id: '',
          userId: '',
          nickname: '系统',
          content: '房主暂时离线，固定房间仍保留，房主重连后即可继续同步',
          type: 'SYSTEM',
        )));
      }
    }
  }

  void _onRemoteState(SyncplayRemoteState state) {
    final p = _params;
    if (p == null) return;
    if (state.setBy == _myName) return;
    final fromVerifiedHost =
        _verifiedHostName.isNotEmpty && state.setBy == _verifiedHostName;
    if (p.isHost) {
      if (p.controlMode != TogetherControlMode.coControl || !state.doSeek)
        return;
    } else if (!fromVerifiedHost) {
      if (p.controlMode != TogetherControlMode.coControl || !state.doSeek)
        return;
    }
    _lastPositionMs = (state.positionSeconds * 1000).round();
    _lastPlaying = !state.paused;
    _emit(TogetherStateSyncEvent(
      positionMs: _lastPositionMs,
      isPlaying: !state.paused,
      doSeek: state.doSeek,
      senderName: state.setBy,
      fromHost: fromVerifiedHost,
    ));
  }

  void _onChatMessage(SyncplayChatMessage chat) {
    final msg = chat.message;
    if (msg.startsWith(dcControlPrefix)) {
      _handleControlChat(chat.username, msg.substring(dcControlPrefix.length));
      return;
    }
    if (_myName.isNotEmpty && chat.username == _myName) return;
    _emit(TogetherChatReceivedEvent(TogetherChatMessage(
      id: '${chat.username}_${DateTime.now().microsecondsSinceEpoch}',
      userId: chat.username,
      nickname: chat.username,
      content: msg,
      isOwner: chat.username == _verifiedHostName,
    )));
  }

  void _handleControlChat(String sender, String command) {
    final p = _params;
    if (p == null) return;
    if (command.startsWith('host:')) {
      final proof = command.substring('host:'.length).trim();
      if (verifyHostClaimProof(
        proof: proof,
        expectedFingerprint: p.ownerFingerprint,
        roomKey: p.room.roomId,
      )) {
        _verifiedHostName = sender;
        _emitMembers();
      }
      return;
    }
    if (sender != _verifiedHostName) return;
    if (command == 'close') {
      _emit(const TogetherTransportClosedEvent('房主已解散当前会话'));
      unawaited(disconnect());
      return;
    }
    if (command.startsWith('kick:')) {
      final target = command.substring('kick:'.length).trim();
      if (target == _myName) {
        _emit(const TogetherTransportClosedEvent('你已被房主移出房间'));
        unawaited(disconnect());
      }
      return;
    }
    final chunk = parseDcMediaCommand(command);
    if (chunk != null && sender != _myName && _assembler.add(chunk)) {
      final media = _assembler.take();
      if (media != null) _emit(TogetherMediaSwitchedEvent(media));
    }
  }

  void _startHeartbeat() {
    _heartbeatTimer?.cancel();
    // Syncplay 官方服约 12.5s 无 State 上报会踢人；每 4s 保活一次（近期发过则跳过）
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (!_connected || _closing || _client == null) return;
      if (DateTime.now().difference(_lastPublishAt).inMilliseconds < 3500)
        return;
      _lastPublishAt = DateTime.now();
      unawaited(_client!.publish(
        positionSeconds: _lastPositionMs / 1000.0,
        paused: !_lastPlaying,
        force: false,
      ));
    });
  }

  void _emit(TogetherTransportEvent event) {
    if (!_events.isClosed) _events.add(event);
  }

  void _emitMembers() {
    final list = _members.toList()..sort();
    _emit(TogetherMembersUpdatedEvent(
      list
          .map((name) => TogetherMember(
              userId: name, nickname: name, isOwner: name == _verifiedHostName))
          .toList(),
      ownerName: _verifiedHostName,
    ));
  }

  @override
  Future<bool> publishPlayback({
    required String action,
    required int positionMs,
    required bool playing,
    bool force = false,
  }) async {
    final client = _client;
    if (!_connected || client == null) return false;
    final p = _params;
    final isHost = p?.isHost ?? false;
    final allowSeek = isHost
        ? (force || action == 'SEEK' || action == 'PLAY' || action == 'PAUSE')
        : force;
    if (!isHost &&
        p?.controlMode != TogetherControlMode.coControl &&
        action != 'HEARTBEAT') {
      return false;
    }
    _lastPositionMs = positionMs;
    _lastPlaying = playing;
    _lastPublishAt = DateTime.now();
    await client.publish(
        positionSeconds: positionMs / 1000.0,
        paused: !playing,
        force: allowSeek);
    return true;
  }

  @override
  Future<bool> switchMedia(TogetherMediaItem media,
      {int positionMs = 0, bool playing = false}) async {
    final client = _client;
    if (!_connected || client == null || !(_params?.isHost ?? false))
      return false;
    final encoded = encodeTogetherMediaPayload(media);
    final label = media.episodeTitle?.isNotEmpty == true
        ? '${media.title} · ${media.episodeTitle}'
        : media.title;
    await client.setFile(
        name: label.length > 240 ? label.substring(0, 240) : label,
        duration: media.duration.toDouble());
    _lastMedia = media;
    if (encoded != _lastMediaHash) {
      _lastMediaHash = encoded;
      await _sendMediaDescription(media, notifyFallback: true);
    }
    await publishPlayback(
        action: playing ? 'PLAY' : 'PAUSE',
        positionMs: positionMs,
        playing: playing,
        force: true);
    return true;
  }

  Future<void> _sendMediaDescription(TogetherMediaItem media,
      {bool notifyFallback = false}) async {
    final client = _client;
    if (!_connected || client == null) return;
    var commands = buildDcMediaCommands(media);
    if (commands.isEmpty) {
      if (notifyFallback) {
        _emit(const TogetherTransportNoticeEvent('当前播放直链过长，已仅携带规则定位同步',
            isError: false));
      }
      commands = buildDcMediaCommands(TogetherMediaItem(
        trackId: media.trackId,
        title: media.title,
        artist: media.artist,
        mediaKind: media.mediaKind,
        episodeTitle: media.episodeTitle,
        episodeIndex: media.episodeIndex,
        ruleTitle: media.ruleTitle,
        seriesTitle: media.seriesTitle,
        ruleLocator: media.ruleLocator,
      ));
    }
    for (final command in commands) {
      await client.sendChat('$dcControlPrefix$command');
    }
  }

  void _resendCurrentState() {
    final media = _lastMedia;
    if (!(_params?.isHost ?? false) || media == null) return;
    unawaited(() async {
      await _sendMediaDescription(media);
      await publishPlayback(
        action: _lastPlaying ? 'PLAY' : 'PAUSE',
        positionMs: _lastPositionMs,
        playing: _lastPlaying,
        force: true,
      );
    }());
  }

  @override
  Future<bool> sendChat(String content) async {
    final client = _client;
    if (!_connected || client == null) return false;
    await client.sendChat(content);
    return true;
  }

  @override
  Future<bool> kickMember(String targetName) async {
    final client = _client;
    final clean = targetName.trim();
    if (!_connected ||
        client == null ||
        !(_params?.isHost ?? false) ||
        clean.isEmpty) return false;
    await client.sendChat('${dcControlPrefix}kick:$clean');
    _members.remove(clean);
    _emitMembers();
    return true;
  }

  @override
  Future<void> closeRoom() async {
    final client = _client;
    if (_connected && client != null && (_params?.isHost ?? false)) {
      try {
        await client.sendChat('${dcControlPrefix}close');
      } catch (_) {}
    }
    await disconnect();
  }

  @override
  Future<void> disconnect() async {
    _closing = true;
    _connected = false;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    final client = _client;
    _client = null;
    _assembler.reset();
    _members.clear();
    _lastMediaHash = '';
    _lastMedia = null;
    if (client != null) {
      await client.disconnect();
    }
  }
}
