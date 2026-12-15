import 'dart:async';
import 'together_models.dart';
import 'together_room_api.dart';
import 'together_stomp_client.dart';
import 'together_transport.dart';

/// 将现有云端 STOMP + REST 链路封装为中立 TogetherTransportAdapter 实现
class CloudStompTransportAdapter implements TogetherTransportAdapter {
  CloudStompTransportAdapter({
    required TogetherRoomApiClient api,
    required TogetherAuthSnapshot Function() authProvider,
    TogetherRealtimeTransport Function()? transportFactory,
  })  : _api = api,
        _authProvider = authProvider,
        _transportFactory = transportFactory;

  final TogetherRoomApiClient _api;
  final TogetherAuthSnapshot Function() _authProvider;
  final TogetherRealtimeTransport Function()? _transportFactory;
  final _events = StreamController<TogetherTransportEvent>.broadcast();

  TogetherStompClient? _stomp;
  String _roomId = '';
  bool _connected = false;

  @override
  TogetherTransportMode get mode => TogetherTransportMode.cloud;

  @override
  bool get isConnected => _connected;

  @override
  Stream<TogetherTransportEvent> get events => _events.stream;

  @override
  Future<void> connect(TogetherConnectParams params) async {
    await disconnect();
    _roomId = params.room.roomId;
    final auth = _authProvider();
    final base = Uri.tryParse(auth.baseUrl);
    if (base == null || base.host.isEmpty) return;
    final wsUri = Uri(
      scheme: base.scheme == 'https' ? 'wss' : 'ws',
      host: base.host,
      port: base.hasPort ? base.port : null,
      path: '/api/music/ws',
      queryParameters: {
        if (auth.token.isNotEmpty) 'token': auth.token,
        if (auth.userId.isNotEmpty) 'userId': auth.userId,
        'roomId': _roomId,
        'nickname': auth.nickname,
      },
    );
    _stomp = TogetherStompClient(
      onMessage: (dest, body) {
        if (!_events.isClosed) _events.add(TogetherRawStompEvent(dest, body));
      },
      onConnectionChanged: (connected) {
        _connected = connected;
        if (!_events.isClosed) _events.add(TogetherConnectionChangedEvent(connected));
      },
      transportFactory: _transportFactory,
    );
    try {
      await _stomp!.connect(wsUri: wsUri, roomId: _roomId);
    } catch (_) {
      _connected = false;
      if (!_events.isClosed) _events.add(const TogetherConnectionChangedEvent(false));
    }
  }

  @override
  Future<void> disconnect() async {
    await _stomp?.disconnect(notify: false);
    _stomp = null;
    _connected = false;
    _roomId = '';
  }

  @override
  Future<bool> publishPlayback({
    required String action,
    required int positionMs,
    required bool playing,
    bool force = false,
  }) async {
    if (_roomId.isEmpty) return false;
    final uid = _authProvider().userId;
    if (action == 'SYNC' &&
        (_stomp?.sendJson('/app/room/$_roomId/playback/sync', {'position': positionMs, 'playing': playing}) ?? false)) {
      return true;
    }
    await _api.postAction('/api/music/room/$_roomId/playback', {
      'operatorUserId': uid,
      'action': action,
      'position': positionMs,
      'playing': playing,
    });
    return true;
  }

  @override
  Future<bool> switchMedia(TogetherMediaItem media, {int positionMs = 0, bool playing = false}) async {
    if (_roomId.isEmpty) return false;
    await _api.postAction('/api/music/room/$_roomId/switch-media', {
      ...media.toMap(),
      'position': positionMs,
      'playing': playing,
      'operatorUserId': _authProvider().userId,
    });
    return true;
  }

  @override
  Future<bool> sendChat(String content) async {
    if (_roomId.isEmpty) return false;
    final auth = _authProvider();
    if (_stomp?.sendJson('/app/room/$_roomId/chat', {'content': content}) ?? false) return true;
    await _api.postAction('/api/music/room/$_roomId/chat', {
      'userId': auth.userId,
      'nickname': auth.nickname,
      'content': content,
    });
    return true;
  }

  @override
  Future<bool> kickMember(String targetName) async => false;

  @override
  Future<void> closeRoom() async {
    if (_roomId.isEmpty) return;
    await _api.postAction('/api/music/room/$_roomId/close', {
      'operatorUserId': _authProvider().userId,
    });
  }
}
