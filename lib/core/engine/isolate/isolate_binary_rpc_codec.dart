import 'dart:convert';
import 'dart:typed_data';

/// Isolate 同步 RPC 二进制响应帧魔法字节（与可打印 UTF-8 JSON 首字节互斥）
const int isolateBinaryFrameMarker = 0x01;

/// Isolate 同步 RPC 文本帧安全上限（32 MB）
const int maxJsonRpcFrameBytes = 32 * 1024 * 1024;

/// Isolate 同步 RPC 二进制帧安全上限（128 MB）
const int maxBinaryRpcFrameBytes = 128 * 1024 * 1024;

/// Host ↔ Worker Isolate 零编码二进制载荷封装（元信息 + 原始字节视图）
class IsolateBinaryPayload {
  final Map<String, dynamic> meta;
  final Uint8List bytes;

  const IsolateBinaryPayload({
    required this.meta,
    required this.bytes,
  });
}

/// IsolateSyncRpcBridge 二进制帧编解码器
///
/// 帧布局：`[1B marker=0x01][4B big-endian metaLen][metaJsonUtf8][rawBodyBytes]`
class IsolateBinaryRpcCodec {
  IsolateBinaryRpcCodec._();

  /// 将元信息与原始字节编码为 `[帧头段, 原始字节]` 分段（零二次大块拷贝）
  static ({Uint8List headerAndMeta, Uint8List body, int totalLength}) encodeParts(
    Map<String, dynamic> meta,
    Uint8List body,
  ) {
    final metaBytes = utf8.encode(jsonEncode(meta));
    final prefix = Uint8List(5 + metaBytes.length);
    prefix[0] = isolateBinaryFrameMarker;
    ByteData.sublistView(prefix, 1, 5).setUint32(0, metaBytes.length, Endian.big);
    prefix.setRange(5, 5 + metaBytes.length, metaBytes);
    return (
      headerAndMeta: prefix,
      body: body,
      totalLength: prefix.length + body.length,
    );
  }

  /// 尝试将完整帧字节解包为 [IsolateBinaryPayload]；非二进制帧返回 null
  static IsolateBinaryPayload? tryDecode(Uint8List frame) {
    if (frame.length < 5 || frame[0] != isolateBinaryFrameMarker) return null;
    final metaLen = ByteData.sublistView(frame, 1, 5).getUint32(0, Endian.big);
    final payloadStart = 5 + metaLen;
    if (payloadStart > frame.length) return null;
    final metaJson = utf8.decode(Uint8List.sublistView(frame, 5, payloadStart));
    final rawMeta = jsonDecode(metaJson);
    final meta = rawMeta is Map<String, dynamic>
        ? rawMeta
        : rawMeta is Map
            ? Map<String, dynamic>.from(rawMeta)
            : <String, dynamic>{};
    return IsolateBinaryPayload(
      meta: meta,
      bytes: Uint8List.sublistView(frame, payloadStart),
    );
  }
}
