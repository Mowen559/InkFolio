import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'isolate_binary_rpc_codec.dart';

typedef SyncRpcSessionHandler = Future<Object?> Function(
  String op,
  Object? payload,
);

/// Worker Isolate <-> 宿主 Isolate 内存环回同步 RPC 桥（基于 `RawSynchronousSocket`）
///
/// 彻底替代“写临时 `$id.json` 磁盘文件 + `sleep()` 死轮询”的跨 Isolate 同步机制，
/// 消除磁盘 I/O 与 Windows Defender 文件锁竞争，实现 0ms 内核级阻塞唤醒。
class IsolateSyncRpcBridge {
  IsolateSyncRpcBridge._();

  static ServerSocket? _server;
  static Future<int>? _starting;
  static int _port = 0;
  static final Map<String, SyncRpcSessionHandler> _sessions = {};
  static final Map<String, Set<Socket>> _activeSockets = {};

  static int get port => _port;
  /// 最近一次 `callSync` 返回 `handled: false` 的 Isolate 本地诊断原因（零跨 Isolate 竞争）
  static String? lastFailureReason;

  static Future<int> ensureStarted() {
    if (_server != null && _port > 0) return Future.value(_port);
    return _starting ??= _startServer();
  }

  static Future<int> _startServer() async {
    try {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      _server = server;
      _port = server.port;
      server.listen(
        _handleClient,
        onError: (_) {},
        onDone: () {
          _server = null;
          _port = 0;
          _starting = null;
        },
      );
      return _port;
    } catch (_) {
      _starting = null;
      return 0;
    }
  }

  static Future<int> registerSession(
    String token,
    SyncRpcSessionHandler handler,
  ) async {
    if (token.isEmpty) return 0;
    _sessions[token] = handler;
    return ensureStarted();
  }

  static void unregisterSession(String? token) {
    if (token == null || token.isEmpty) return;
    _sessions.remove(token);
    final sockets = _activeSockets.remove(token);
    if (sockets != null) {
      for (final socket in sockets.toList()) {
        try {
          socket.destroy();
        } catch (_) {}
      }
    }
  }

  static Future<void> shutdown() async {
    _sessions.clear();
    final activeGroups = _activeSockets.values.toList();
    _activeSockets.clear();
    for (final group in activeGroups) {
      for (final socket in group.toList()) {
        try {
          socket.destroy();
        } catch (_) {}
      }
    }
    final srv = _server;
    _server = null;
    _port = 0;
    _starting = null;
    if (srv != null) {
      await srv.close();
    }
  }

  static Future<void> _handleClient(Socket socket) async {
    String token = '';
    try {
      final reqBytes = await _readAsyncFrame(socket).timeout(
        const Duration(seconds: 5),
        onTimeout: () => null,
      );
      if (reqBytes == null) {
        socket.destroy();
        return;
      }
      final req = jsonDecode(utf8.decode(reqBytes)) as Map<String, dynamic>;
      token = req['token']?.toString() ?? '';
      final op = req['op']?.toString() ?? '';
      final payload = req['payload'];
      final handler = _sessions[token];

      Object? rawData;
      Object? respObj;
      if (handler == null) {
        respObj = {'ok': false, 'error': 'SESSION_CLOSED'};
      } else {
        if (token.isNotEmpty) {
          (_activeSockets[token] ??= <Socket>{}).add(socket);
        }
        try {
          final data = await handler(op, payload).timeout(
            const Duration(seconds: 45),
          );
          if (_sessions.containsKey(token)) {
            if (data is IsolateBinaryPayload) {
              rawData = data;
            } else {
              respObj = {'ok': true, 'data': data};
            }
          } else {
            respObj = {'ok': false, 'error': 'SESSION_CLOSED'};
          }
        } on TimeoutException {
          respObj = {'ok': false, 'error': 'HOST_RPC_TIMEOUT'};
        } catch (err) {
          respObj = {'ok': false, 'error': err.toString()};
        }
      }
      if (token.isNotEmpty && !_sessions.containsKey(token) && handler != null) {
        return;
      }
      if (rawData is IsolateBinaryPayload) {
        final parts = IsolateBinaryRpcCodec.encodeParts(rawData.meta, rawData.bytes);
        socket.add(_encodeLength(parts.totalLength));
        socket.add(parts.headerAndMeta);
        if (parts.body.isNotEmpty) {
          socket.add(parts.body);
        }
      } else {
        final respBytes = utf8.encode(jsonEncode(respObj));
        socket.add(_encodeLength(respBytes.length));
        socket.add(respBytes);
      }
      await socket.flush().timeout(
        const Duration(seconds: 2),
        onTimeout: () {},
      );
    } catch (_) {
      // 忽略客户端提前断开
    } finally {
      if (token.isNotEmpty) {
        final set = _activeSockets[token];
        set?.remove(socket);
        if (set != null && set.isEmpty) {
          _activeSockets.remove(token);
        }
      }
      try {
        socket.destroy();
      } catch (_) {}
    }
  }

  static Future<Uint8List?> _readAsyncFrame(Socket socket) async {
    final builder = BytesBuilder(copy: false);
    int? expectedLength;
    await for (final chunk in socket) {
      builder.add(chunk);
      if (expectedLength == null && builder.length >= 4) {
        final header = builder.toBytes();
        expectedLength =
            ByteData.sublistView(header, 0, 4).getUint32(0, Endian.big);
        if (expectedLength > 32 * 1024 * 1024) return null;
      }
      if (expectedLength != null && builder.length >= 4 + expectedLength) {
        final full = builder.takeBytes();
        return Uint8List.sublistView(full, 4, 4 + expectedLength);
      }
    }
    return null;
  }

  static Uint8List _encodeLength(int len) {
    final bd = ByteData(4)..setUint32(0, len, Endian.big);
    return bd.buffer.asUint8List();
  }

  /// Worker Isolate 同步阻塞调用宿主（内核级唤醒，零磁盘、零轮询）
  static ({bool handled, Object? data}) callSync({
    required int port,
    required String token,
    required String op,
    required Object? payload,
  }) =>
      _callSyncInternal(
        port: port,
        token: token,
        op: op,
        payload: payload,
        maxResponseBytes: maxJsonRpcFrameBytes,
      );

  /// Worker Isolate 同步阻塞调用宿主并返回原生二进制帧（零 Base64/JSON 二次拷贝）
  static ({bool handled, IsolateBinaryPayload? data}) callSyncBinary({
    required int port,
    required String token,
    required String op,
    required Object? payload,
  }) {
    final res = _callSyncInternal(
      port: port,
      token: token,
      op: op,
      payload: payload,
      maxResponseBytes: maxBinaryRpcFrameBytes,
    );
    return (
      handled: res.handled,
      data: res.data is IsolateBinaryPayload ? res.data as IsolateBinaryPayload : null,
    );
  }

  static ({bool handled, Object? data}) _callSyncInternal({
    required int port,
    required String token,
    required String op,
    required Object? payload,
    required int maxResponseBytes,
  }) {
    if (port <= 0 || token.isEmpty) {
      lastFailureReason = port <= 0 ? 'PORT_DISABLED' : 'EMPTY_TOKEN';
      return (handled: false, data: null);
    }
    lastFailureReason = null;
    RawSynchronousSocket? socket;
    try {
      socket = RawSynchronousSocket.connectSync(InternetAddress.loopbackIPv4, port);
      final reqBytes = utf8.encode(jsonEncode({
        'token': token,
        'op': op,
        'payload': payload,
      }));
      socket.writeFromSync(_encodeLength(reqBytes.length));
      socket.writeFromSync(reqBytes);

      final lenBuf = _readExactSync(socket, 4);
      if (lenBuf == null) {
        lastFailureReason = 'SOCKET_CLOSED';
        return (handled: false, data: null);
      }
      final respLen = ByteData.sublistView(lenBuf, 0, 4).getUint32(0, Endian.big);
      if (respLen <= 0 || respLen > maxResponseBytes) {
        lastFailureReason = respLen <= 0 ? 'EMPTY_FRAME' : 'OVERSIZED_FRAME:$respLen';
        return (handled: false, data: null);
      }
      final bodyBuf = _readExactSync(socket, respLen);
      if (bodyBuf == null) {
        lastFailureReason = 'TRUNCATED_FRAME';
        return (handled: false, data: null);
      }

      final binary = IsolateBinaryRpcCodec.tryDecode(bodyBuf);
      if (binary != null) {
        return (handled: true, data: binary);
      }
      final decoded = jsonDecode(utf8.decode(bodyBuf));
      if (decoded is Map && decoded['ok'] == true) {
        return (handled: true, data: decoded['data']);
      }
      if (decoded is Map && decoded['error'] == 'SESSION_CLOSED') {
        lastFailureReason = 'SESSION_CLOSED';
        return (handled: false, data: null);
      }
      return (handled: true, data: null);
    } catch (e) {
      lastFailureReason = 'SOCKET_ERROR:${e.runtimeType}';
      return (handled: false, data: null);
    } finally {
      try {
        socket?.closeSync();
      } catch (_) {}
    }
  }

  static Uint8List? _readExactSync(RawSynchronousSocket socket, int length) {
    final out = Uint8List(length);
    var offset = 0;
    while (offset < length) {
      final read = socket.readIntoSync(out, offset, length);
      if (read <= 0) return null;
      offset += read;
    }
    return out;
  }
}
