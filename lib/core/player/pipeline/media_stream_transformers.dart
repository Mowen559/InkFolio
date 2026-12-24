import 'dart:async';
import 'dart:typed_data';
import 'package:pointycastle/export.dart';
import '../hiker_web_proxy_service.dart';
import 'media_transform_plan.dart';

/// 恒定内存纯流式媒体变换算子工厂（供在线音视频代理、离线下载与图片复用）
class MediaStreamTransformers {
  MediaStreamTransformers._();

  /// 将不可变 [MediaTransformPlan] 绑定为流式 [StreamTransformer]
  static StreamTransformer<Uint8List, Uint8List> buildForPlan(
    MediaTransformPlan plan, {
    int startOffset = 0,
    WasmTransformInstance? wasmInstance,
  }) {
    return StreamTransformer<Uint8List, Uint8List>.fromBind((source) {
      Stream<Uint8List> current = source;
      for (final op in plan.ops) {
        current = switch (op) {
          SkipPrefixOp(:final byteCount) => current.transform(SkipPrefixTransformer(byteCount)),
          SyncAlignOp() => current.transform(const SyncAlignTransformer()),
          AesCtrOp(:final key, :final iv) => current.transform(
              AesCtrStreamTransformer(key: key, iv: iv, startOffset: startOffset),
            ),
          AesCbcOp(:final key, :final iv, :final pkcs7Pad) => current.transform(
              AesCbcStreamTransformer(key: key, iv: iv, pkcs7Pad: pkcs7Pad),
            ),
          XorOp(:final mask) => current.transform(
              XorStreamTransformer(mask: mask, startOffset: startOffset),
            ),
          WasmOp() => wasmInstance != null
              ? current.transform(WasmStreamTransformer(wasmInstance, startOffset: startOffset))
              : throw UnsupportedError('WASM runtime not registered'),
        };
      }
      return current;
    });
  }

  /// 计算跳过指定前缀字节后发往上游的 Range 头（仅当 [skipBytes] > 0）
  static String? rewriteRangeForSkip(String? clientRange, int skipBytes) {
    if (skipBytes <= 0 || clientRange == null || clientRange.trim().isEmpty) {
      return clientRange;
    }
    final m = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(clientRange.trim());
    if (m == null) return clientRange;
    final startStr = m.group(1) ?? '';
    final endStr = m.group(2) ?? '';
    final start = startStr.isEmpty ? 0 : int.parse(startStr);
    final newStart = start + skipBytes;
    if (endStr.isEmpty) return 'bytes=$newStart-';
    final end = int.parse(endStr);
    return 'bytes=$newStart-${end + skipBytes}';
  }

  /// 计算初始 128-bit Counter 块加上 [blockIncrement] 后的新 Counter（大端）
  static Uint8List incrementCounterBlock(Uint8List iv, int blockIncrement) {
    final out = Uint8List.fromList(iv);
    var carry = blockIncrement;
    for (var i = out.length - 1; i >= 0 && carry > 0; i--) {
      final sum = out[i] + (carry & 0xFF);
      out[i] = sum & 0xFF;
      carry = (carry >> 8) + (sum >> 8);
    }
    return out;
  }
}

/// 丢弃流开头固定 `byteCount` 字节，后续 chunk 零拷贝透传
class SkipPrefixTransformer extends StreamTransformerBase<Uint8List, Uint8List> {
  final int byteCount;
  const SkipPrefixTransformer(this.byteCount);

  @override
  Stream<Uint8List> bind(Stream<Uint8List> stream) async* {
    var remaining = byteCount;
    await for (final chunk in stream) {
      if (chunk.isEmpty) continue;
      if (remaining <= 0) {
        yield chunk;
      } else if (remaining >= chunk.length) {
        remaining -= chunk.length;
      } else {
        yield Uint8List.sublistView(chunk, remaining);
        remaining = 0;
      }
    }
  }
}

/// 仅缓冲流开头最多 64KB 寻找 TS 同步头（直接复用 [HikerWebProxyService.stripFakeImageHeaderToTs]），之后零拷贝透传
class SyncAlignTransformer extends StreamTransformerBase<Uint8List, Uint8List> {
  static const int maxProbeBytes = 65536;
  const SyncAlignTransformer();

  @override
  Stream<Uint8List> bind(Stream<Uint8List> stream) async* {
    var aligned = false;
    final probe = BytesBuilder(copy: false);
    await for (final chunk in stream) {
      if (chunk.isEmpty) continue;
      if (aligned) {
        yield chunk;
        continue;
      }
      probe.add(chunk);
      final buf = probe.toBytes();
      final stripped = HikerWebProxyService.stripFakeImageHeaderToTs(buf);
      if (stripped.length < buf.length || buf.length >= maxProbeBytes) {
        aligned = true;
        probe.clear();
        yield stripped;
      }
    }
    if (!aligned && probe.isNotEmpty) {
      yield HikerWebProxyService.stripFakeImageHeaderToTs(probe.takeBytes());
    }
  }
}

/// AES-128-CTR 纯流式解密（支持任意字节偏移 `startOffset`，恒定内存）
class AesCtrStreamTransformer extends StreamTransformerBase<Uint8List, Uint8List> {
  final Uint8List key;
  final Uint8List iv;
  final int startOffset;
  const AesCtrStreamTransformer({
    required this.key,
    required this.iv,
    this.startOffset = 0,
  });

  @override
  Stream<Uint8List> bind(Stream<Uint8List> stream) async* {
    final blockIndex = startOffset ~/ 16;
    final innerOffset = startOffset % 16;
    final counter = MediaStreamTransformers.incrementCounterBlock(iv, blockIndex);
    final cipher = CTRStreamCipher(AESEngine())
      ..init(false, ParametersWithIV(KeyParameter(key), counter));

    if (innerOffset > 0) {
      cipher.process(Uint8List(innerOffset));
    }
    await for (final chunk in stream) {
      if (chunk.isEmpty) continue;
      yield cipher.process(chunk);
    }
  }
}

/// AES-128-CBC 纯流式解密（仅维持 <= 32B 尾块缓冲，边收边解，结束时去 PKCS7）
class AesCbcStreamTransformer extends StreamTransformerBase<Uint8List, Uint8List> {
  final Uint8List key;
  final Uint8List iv;
  final bool pkcs7Pad;
  const AesCbcStreamTransformer({
    required this.key,
    required this.iv,
    this.pkcs7Pad = true,
  });

  @override
  Stream<Uint8List> bind(Stream<Uint8List> stream) async* {
    final cipher = CBCBlockCipher(AESEngine())
      ..init(false, ParametersWithIV(KeyParameter(key), iv));
    var carry = Uint8List(0);

    await for (final chunk in stream) {
      if (chunk.isEmpty) continue;
      final combined = carry.isEmpty
          ? chunk
          : (BytesBuilder(copy: false)
                ..add(carry)
                ..add(chunk))
              .takeBytes();
      final reserveTail = pkcs7Pad ? 16 : 0;
      final decLen = ((combined.length - reserveTail) ~/ 16) * 16;
      if (decLen > 0) {
        final out = Uint8List(decLen);
        for (var i = 0; i < decLen; i += 16) {
          cipher.processBlock(combined, i, out, i);
        }
        yield out;
        carry = Uint8List.fromList(Uint8List.sublistView(combined, decLen));
      } else {
        carry = Uint8List.fromList(combined);
      }
    }

    if (carry.isNotEmpty) {
      if (carry.length % 16 != 0) {
        throw const FormatException('AES-CBC stream length is not a multiple of 16');
      }
      final out = Uint8List(carry.length);
      for (var i = 0; i < carry.length; i += 16) {
        cipher.processBlock(carry, i, out, i);
      }
      if (pkcs7Pad && out.isNotEmpty) {
        final pad = out.last;
        if (pad > 0 && pad <= 16 && pad <= out.length) {
          var valid = true;
          for (var i = out.length - pad; i < out.length; i++) {
            if (out[i] != pad) {
              valid = false;
              break;
            }
          }
          yield valid ? Uint8List.sublistView(out, 0, out.length - pad) : out;
          return;
        }
      }
      yield out;
    }
  }
}

/// 循环掩码 XOR 纯流式算子（支持任意 Range 偏移）
class XorStreamTransformer extends StreamTransformerBase<Uint8List, Uint8List> {
  final Uint8List mask;
  final int startOffset;
  const XorStreamTransformer({required this.mask, this.startOffset = 0});

  @override
  Stream<Uint8List> bind(Stream<Uint8List> stream) async* {
    var offset = startOffset;
    final len = mask.length;
    await for (final chunk in stream) {
      if (chunk.isEmpty) continue;
      final out = Uint8List(chunk.length);
      for (var i = 0; i < chunk.length; i++) {
        out[i] = chunk[i] ^ mask[(offset + i) % len];
      }
      offset += chunk.length;
      yield out;
    }
  }
}

/// 二期 WASM 算子流式适配壳
class WasmStreamTransformer extends StreamTransformerBase<Uint8List, Uint8List> {
  final WasmTransformInstance instance;
  final int startOffset;
  const WasmStreamTransformer(this.instance, {this.startOffset = 0});

  @override
  Stream<Uint8List> bind(Stream<Uint8List> stream) async* {
    var offset = startOffset;
    try {
      await for (final chunk in stream) {
        if (chunk.isEmpty) continue;
        final out = instance.transformChunk(chunk, byteOffset: offset);
        offset += chunk.length;
        if (out.isNotEmpty) yield out;
      }
    } finally {
      instance.dispose();
    }
  }
}
