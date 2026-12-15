import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'syncplay_ack_tracker.dart';

class SyncplayException implements Exception {
  const SyncplayException(this.message);
  final String message;
  @override
  String toString() => message;
}

enum SyncplayRoomEventKind { userJoined, userLeft, fileSet, unknown }

class SyncplayRoomEvent {
  const SyncplayRoomEvent({
    required this.kind,
    this.username = '',
    this.fileName = '',
    this.duration = 0,
  });

  final SyncplayRoomEventKind kind;
  final String username;
  final String fileName;
  final double duration;
}

class SyncplayRemoteState {
  const SyncplayRemoteState({
    required this.positionSeconds,
    required this.paused,
    required this.doSeek,
    required this.setBy,
  });

  final double positionSeconds;
  final bool paused;
  final bool doSeek;
  final String setBy;
}

class SyncplayChatMessage {
  const SyncplayChatMessage({required this.username, required this.message});
  final String username;
  final String message;
}

abstract class SyncplayTransport {
  Stream<SyncplayRoomEvent> get roomEvents;
  Stream<SyncplayRemoteState> get stateEvents;
  Stream<String> get errors;
  Stream<SyncplayChatMessage> get chatEvents;
  Stream<List<String>> get rosterEvents;

  String? get assignedUsername;

  Future<void> connect({required bool enableTls});
  Future<void> joinRoom({required String room, required String username});
  Future<void> setFile({required String name, double duration = 0, int size = 0});
  Future<void> sendChat(String message);
  Future<void> requestList();
  Future<void> publish({required double positionSeconds, required bool paused, bool force = false});
  Future<void> disconnect();
}

/// 基于 RawSocket + RawSecureSocket STARTTLS 的轻量 Syncplay 协议客户端
class SyncplayClient implements SyncplayTransport {
  SyncplayClient({required this.host, required this.port});

  final String host;
  final int port;

  final _roomCtrl = StreamController<SyncplayRoomEvent>.broadcast();
  final _stateCtrl = StreamController<SyncplayRemoteState>.broadcast();
  final _errCtrl = StreamController<String>.broadcast();
  final _chatCtrl = StreamController<SyncplayChatMessage>.broadcast();
  final _rosterCtrl = StreamController<List<String>>.broadcast();
  final SyncplayAckTracker _ackTracker = SyncplayAckTracker();

  RawSocket? _rawSocket;
  RawSecureSocket? _secureSocket;
  StreamSubscription<RawSocketEvent>? _sub;
  final StringBuffer _lineBuffer = StringBuffer();
  final List<int> _byteCarry = [];

  Completer<void>? _helloCompleter;
  Completer<void>? _tlsCompleter;
  String? _assignedUsername;
  String _joinedRoom = '';
  bool _closed = false;

  @override
  Stream<SyncplayRoomEvent> get roomEvents => _roomCtrl.stream;
  @override
  Stream<SyncplayRemoteState> get stateEvents => _stateCtrl.stream;
  @override
  Stream<String> get errors => _errCtrl.stream;
  @override
  Stream<SyncplayChatMessage> get chatEvents => _chatCtrl.stream;
  @override
  Stream<List<String>> get rosterEvents => _rosterCtrl.stream;
  @override
  String? get assignedUsername => _assignedUsername;

  @override
  Future<void> connect({required bool enableTls}) async {
    _closed = false;
    _ackTracker.reset();
    final socket = await RawSocket.connect(host, port).timeout(const Duration(seconds: 8));
    _rawSocket = socket;
    _attachRawListener(socket);
    if (enableTls) {
      await _performStartTls(socket);
    }
  }

  void _attachRawListener(RawSocket socket) {
    _sub?.cancel();
    _sub = socket.listen(
      (event) {
        if (event == RawSocketEvent.read) {
          final bytes = socket.read();
          if (bytes != null && bytes.isNotEmpty) {
            _consumeBytes(bytes);
          }
        } else if (event == RawSocketEvent.readClosed || event == RawSocketEvent.closed) {
          if (!_closed && !_errCtrl.isClosed) {
            _errCtrl.add('中继服务器连接已断开');
          }
        }
      },
      onError: (Object err) {
        if (!_closed && !_errCtrl.isClosed) _errCtrl.add('$err');
      },
    );
  }

  Future<void> _performStartTls(RawSocket socket) async {
    final completer = Completer<void>();
    _tlsCompleter = completer;
    _sendJson({'TLS': {'startTLS': 'send'}});
    await completer.future.timeout(const Duration(seconds: 8));
    // dart:io RawSocket 为单订阅流，必须将原 subscription 直接移交 RawSecureSocket，严禁 cancel 后二次 listen
    final existingSub = _sub;
    _sub = null;
    _lineBuffer.clear();
    _byteCarry.clear();
    try {
      final secure = await RawSecureSocket.secure(
        socket,
        subscription: existingSub,
        host: host,
        onBadCertificate: (_) => true,
      ).timeout(const Duration(seconds: 8));
      _secureSocket = secure;
      _attachRawListener(secure);
    } catch (_) {
      await existingSub?.cancel();
      rethrow;
    }
  }

  @override
  Future<void> joinRoom({required String room, required String username}) async {
    _joinedRoom = room;
    _assignedUsername = username;
    final helloDone = Completer<void>();
    _helloCompleter = helloDone;
    _sendJson({
      'Hello': {
        'username': username,
        'room': {'name': room},
        'version': '1.7.0',
        'features': {'sharedPlaylists': false, 'chat': true, 'featureList': true, 'readiness': false, 'managedRooms': false},
      },
    });
    await helloDone.future.timeout(const Duration(seconds: 8));
    await requestList();
  }

  @override
  Future<void> setFile({required String name, double duration = 0, int size = 0}) async {
    if (_joinedRoom.isEmpty) return;
    _sendJson({
      'Set': {
        _joinedRoom: {
          'file': {'name': name, 'duration': duration, 'size': size},
        },
      },
    });
  }

  @override
  Future<void> sendChat(String message) async {
    _sendJson({'Chat': message});
  }

  @override
  Future<void> requestList() async {
    _sendJson({'List': null});
  }

  @override
  Future<void> publish({required double positionSeconds, required bool paused, bool force = false}) async {
    final nowSec = DateTime.now().millisecondsSinceEpoch / 1000.0;
    final state = buildSyncplayStatePayload(
      positionSeconds: positionSeconds,
      paused: paused,
      doSeek: force,
      clientLatencyCalculation: nowSec,
      clientRtt: 0.05,
      ignoringOnTheFly: _ackTracker.takeOutgoing(),
      latencyCalculation: _ackTracker.takeLatencyCalculation(),
    );
    _sendJson({'State': state});
  }

  void _sendJson(Map<String, dynamic> payload) {
    final raw = '${jsonEncode(payload)}\r\n';
    final bytes = utf8.encode(raw);
    final active = _secureSocket ?? _rawSocket;
    if (active == null) return;
    var offset = 0;
    while (offset < bytes.length) {
      final written = active.write(bytes, offset);
      if (written <= 0) break;
      offset += written;
    }
  }

  void _consumeBytes(List<int> incoming) {
    final all = _byteCarry.isEmpty ? incoming : [..._byteCarry, ...incoming];
    _byteCarry.clear();
    var validEnd = all.length;
    while (validEnd > 0 && validEnd > all.length - 4) {
      try {
        _lineBuffer.write(utf8.decode(all.sublist(0, validEnd)));
        break;
      } catch (_) {
        validEnd--;
      }
    }
    if (validEnd < all.length) _byteCarry.addAll(all.sublist(validEnd));
    final text = _lineBuffer.toString();
    final parts = text.split('\n');
    _lineBuffer.clear();
    if (!text.endsWith('\n')) {
      _lineBuffer.write(parts.removeLast());
    } else if (parts.isNotEmpty && parts.last.isEmpty) {
      parts.removeLast();
    }
    for (final line in parts) {
      final trimmed = line.trim();
      if (trimmed.isNotEmpty) _handleLine(trimmed);
    }
  }

  void _handleLine(String line) {
    try {
      final decoded = jsonDecode(line);
      if (decoded is! Map) return;
      final map = Map<String, dynamic>.from(decoded);
      if (map['TLS'] is Map) {
        final flag = '${map['TLS']['startTLS']}'.toLowerCase();
        if (flag == 'true') {
          if (_tlsCompleter != null && !_tlsCompleter!.isCompleted) {
            _tlsCompleter!.complete();
          }
          _tlsCompleter = null;
        } else if (flag == 'false') {
          if (_tlsCompleter != null && !_tlsCompleter!.isCompleted) {
            _tlsCompleter!.completeError(StateError('中继节点未开启或拒绝 STARTTLS 安全连接'));
          }
          _tlsCompleter = null;
        }
      }
      if (map['Hello'] is Map) {
        final hello = Map<String, dynamic>.from(map['Hello'] as Map);
        final serverName = hello['username']?.toString().trim() ?? '';
        if (serverName.isNotEmpty) _assignedUsername = serverName;
        if (_helloCompleter != null && !_helloCompleter!.isCompleted) {
          _helloCompleter!.complete();
        }
      }
      if (map['Error'] is Map) {
        final msg = map['Error']['message']?.toString() ?? 'Syncplay error';
        if (!_errCtrl.isClosed) _errCtrl.add(msg);
      }
      if (map['Chat'] is Map) {
        final chat = Map<String, dynamic>.from(map['Chat'] as Map);
        if (!_chatCtrl.isClosed) {
          _chatCtrl.add(SyncplayChatMessage(
            username: '${chat['username'] ?? ''}',
            message: '${chat['message'] ?? ''}',
          ));
        }
      }
      if (map['List'] is Map) _handleList(Map<String, dynamic>.from(map['List'] as Map));
      if (map['Set'] is Map) _handleSet(Map<String, dynamic>.from(map['Set'] as Map));
      if (map['State'] is Map) _handleState(Map<String, dynamic>.from(map['State'] as Map));
    } catch (_) {}
  }

  void _handleList(Map<String, dynamic> listMap) {
    final roomUsers = listMap[_joinedRoom];
    if (roomUsers is! Map || _rosterCtrl.isClosed) return;
    _rosterCtrl.add(roomUsers.keys.map((e) => '$e').toList()..sort());
  }

  void _handleSet(Map<String, dynamic> setMap) {
    for (final entry in setMap.values) {
      if (entry is! Map) continue;
      final roomObj = Map<String, dynamic>.from(entry);
      final userObj = roomObj['user'];
      if (userObj is Map) {
        userObj.forEach((uname, evt) {
          if (evt is Map && evt['event'] is Map) {
            final ev = Map<String, dynamic>.from(evt['event'] as Map);
            if (ev.containsKey('joined') && !_roomCtrl.isClosed) {
              _roomCtrl.add(SyncplayRoomEvent(kind: SyncplayRoomEventKind.userJoined, username: '$uname'));
            } else if (ev.containsKey('left') && !_roomCtrl.isClosed) {
              _roomCtrl.add(SyncplayRoomEvent(kind: SyncplayRoomEventKind.userLeft, username: '$uname'));
            }
          }
          if (evt is Map && evt['file'] is Map && !_roomCtrl.isClosed) {
            final f = Map<String, dynamic>.from(evt['file'] as Map);
            _roomCtrl.add(SyncplayRoomEvent(
              kind: SyncplayRoomEventKind.fileSet,
              username: '$uname',
              fileName: '${f['name'] ?? ''}',
              duration: (f['duration'] as num?)?.toDouble() ?? 0,
            ));
          }
        });
      }
    }
  }

  void _handleState(Map<String, dynamic> stateMap) {
    _ackTracker.observe(stateMap);
    final playstate = stateMap['playstate'];
    if (playstate is! Map || _stateCtrl.isClosed) return;
    _stateCtrl.add(SyncplayRemoteState(
      positionSeconds: (playstate['position'] as num?)?.toDouble() ?? 0,
      paused: playstate['paused'] == true,
      doSeek: playstate['doSeek'] == true,
      setBy: '${playstate['setBy'] ?? ''}',
    ));
  }

  @override
  Future<void> disconnect() async {
    _closed = true;
    await _sub?.cancel();
    _sub = null;
    try {
      await _secureSocket?.close();
    } catch (_) {}
    try {
      await _rawSocket?.close();
    } catch (_) {}
    _secureSocket = null;
    _rawSocket = null;
    _ackTracker.reset();
    await _roomCtrl.close();
    await _stateCtrl.close();
    await _errCtrl.close();
    await _chatCtrl.close();
    await _rosterCtrl.close();
  }
}
