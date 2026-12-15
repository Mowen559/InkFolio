import 'dart:async';
import 'dart:convert';
import 'dart:io';

abstract class TogetherRealtimeTransport {
  Stream<String> get messages;
  Future<void> connect(Uri uri);
  void send(String frame);
  Future<void> close();
}

class _IoWebSocketTransport implements TogetherRealtimeTransport {
  WebSocket? _socket;
  final StreamController<String> _controller = StreamController<String>.broadcast();
  StreamSubscription? _sub;

  @override
  Stream<String> get messages => _controller.stream;

  @override
  Future<void> connect(Uri uri) async {
    _socket = await WebSocket.connect(uri.toString()).timeout(const Duration(seconds: 8));
    _socket!.pingInterval = const Duration(seconds: 20);
    _sub = _socket!.listen(
      (data) {
        if (data is String) {
          _controller.add(data);
        } else if (data is List<int>) {
          _controller.add(utf8.decode(data, allowMalformed: true));
        }
      },
      onError: (Object error) {
        if (!_controller.isClosed) _controller.addError(error);
      },
      onDone: () {
        if (!_controller.isClosed) _controller.close();
      },
    );
  }

  @override
  void send(String frame) {
    _socket?.add(frame);
  }

  @override
  Future<void> close() async {
    await _sub?.cancel();
    _sub = null;
    await _socket?.close();
    _socket = null;
    if (!_controller.isClosed) {
      await _controller.close();
    }
  }
}

class StompFrame {
  final String command;
  final Map<String, String> headers;
  final String body;

  const StompFrame({
    required this.command,
    required this.headers,
    required this.body,
  });
}

String encodeStompFrame(
  String command, {
  Map<String, String> headers = const {},
  String body = '',
}) {
  final buf = StringBuffer()..writeln(command);
  headers.forEach((key, value) {
    buf.writeln('$key:$value');
  });
  buf.writeln();
  if (body.isNotEmpty) {
    buf.write(body);
  }
  buf.write('\u0000');
  return buf.toString();
}

StompFrame? decodeStompFrame(String raw) {
  final trimmed = raw.replaceAll('\r\n', '\n');
  if (trimmed.trim().isEmpty) return null;
  final nullIdx = trimmed.indexOf('\u0000');
  final packet = nullIdx >= 0 ? trimmed.substring(0, nullIdx) : trimmed;
  final lines = packet.split('\n');
  if (lines.isEmpty) return null;
  final command = lines.first.trim();
  if (command.isEmpty) return null;

  final headers = <String, String>{};
  var bodyStartIndex = lines.length;
  for (var i = 1; i < lines.length; i++) {
    final line = lines[i];
    if (line.isEmpty) {
      bodyStartIndex = i + 1;
      break;
    }
    final colon = line.indexOf(':');
    if (colon > 0) {
      headers[line.substring(0, colon).trim()] = line.substring(colon + 1).trim();
    }
  }
  final body = bodyStartIndex < lines.length ? lines.sublist(bodyStartIndex).join('\n') : '';
  return StompFrame(command: command, headers: headers, body: body);
}

class TogetherStompClient {
  final TogetherRealtimeTransport Function() _transportFactory;
  final void Function(String destination, Map<String, dynamic> body) onMessage;
  final void Function(bool connected)? onConnectionChanged;
  final void Function(String error)? onError;

  TogetherRealtimeTransport? _transport;
  StreamSubscription<String>? _sub;
  Timer? _heartbeatTimer;
  String? _roomId;
  bool _connected = false;
  bool _disposed = false;

  TogetherStompClient({
    required this.onMessage,
    this.onConnectionChanged,
    this.onError,
    TogetherRealtimeTransport Function()? transportFactory,
  }) : _transportFactory = transportFactory ?? (() => _IoWebSocketTransport());

  bool get isConnected => _connected;

  Future<void> connect({
    required Uri wsUri,
    required String roomId,
  }) async {
    await disconnect(notify: false);
    _disposed = false;
    _roomId = roomId;
    final transport = _transportFactory();
    _transport = transport;
    _sub = transport.messages.listen(
      _handleRawMessage,
      onError: (Object err) {
        _setConnected(false);
        onError?.call('$err');
      },
      onDone: () {
        _setConnected(false);
      },
    );
    await transport.connect(wsUri);
    transport.send(encodeStompFrame(
      'CONNECT',
      headers: const {
        'accept-version': '1.2,1.1',
        'heart-beat': '15000,15000',
        'host': 'deepcloud',
      },
    ));
  }

  void _handleRawMessage(String raw) {
    final frame = decodeStompFrame(raw);
    if (frame == null) return;
    if (frame.command == 'CONNECTED') {
      _setConnected(true);
      _subscribeRoomTopics();
      _startHeartbeat();
      return;
    }
    if (frame.command == 'ERROR') {
      onError?.call(frame.body.isNotEmpty ? frame.body : (frame.headers['message'] ?? 'STOMP error'));
      return;
    }
    if (frame.command == 'MESSAGE') {
      final dest = frame.headers['destination'] ?? '';
      if (dest.isEmpty || frame.body.trim().isEmpty) return;
      try {
        final decoded = jsonDecode(frame.body);
        if (decoded is Map) {
          onMessage(dest, Map<String, dynamic>.from(decoded));
        }
      } catch (_) {}
    }
  }

  void _subscribeRoomTopics() {
    final rid = _roomId;
    final transport = _transport;
    if (rid == null || rid.isEmpty || transport == null) return;
    final topics = [
      '/topic/room/$rid/playback',
      '/topic/room/$rid/queue',
      '/topic/room/$rid/members',
      '/topic/room/$rid/chat',
    ];
    for (var i = 0; i < topics.length; i++) {
      transport.send(encodeStompFrame(
        'SUBSCRIBE',
        headers: {
          'id': 'sub-$i',
          'destination': topics[i],
        },
      ));
    }
  }

  void _startHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (_connected && !_disposed) {
        try {
          _transport?.send('\n');
        } catch (_) {}
      }
    });
  }

  bool sendJson(String destination, Map<String, dynamic> payload) {
    final transport = _transport;
    if (!_connected || transport == null) return false;
    transport.send(encodeStompFrame(
      'SEND',
      headers: {
        'destination': destination,
        'content-type': 'application/json',
      },
      body: jsonEncode(payload),
    ));
    return true;
  }

  void _setConnected(bool value) {
    if (_connected == value) return;
    _connected = value;
    onConnectionChanged?.call(value);
  }

  Future<void> disconnect({bool notify = true}) async {
    _disposed = true;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    await _sub?.cancel();
    _sub = null;
    final transport = _transport;
    _transport = null;
    if (notify) {
      _setConnected(false);
    } else {
      _connected = false;
    }
    try {
      await transport?.close();
    } catch (_) {}
  }
}
