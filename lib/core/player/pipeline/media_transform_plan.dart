import 'package:flutter/foundation.dart';
import '../hiker_web_proxy_service.dart';

/// 媒体变换执行后端分层
enum TransformBackend { native, js, wasm, sidecar }

/// 外部 `.wasm` 流处理运行时抽象（二期对接 `wasm_run` / `wasm_run_flutter`，MVP 零原生依赖）
abstract interface class WasmTransformRuntime {
  /// 加载并校验 `.wasm` 模块（约束：模块 <= 4MB，线性内存 <= 16MB）
  Future<WasmTransformInstance> instantiate(
    Uint8List wasmBytes, {
    required Uint8List config,
  });
}

abstract interface class WasmTransformInstance {
  Uint8List transformChunk(Uint8List input, {required int byteOffset});
  void dispose();
}

/// 不可变流变换算子（sealed class，便于详尽分派与组合）
sealed class TransformOp {
  const TransformOp();

  bool get isRandomAccessSafe;
}

final class SkipPrefixOp extends TransformOp {
  final int byteCount; // 0..16384
  const SkipPrefixOp(this.byteCount);

  @override
  bool get isRandomAccessSafe => true;
}

final class SyncAlignOp extends TransformOp {
  final int syncByte;
  final int packetLength;
  const SyncAlignOp({this.syncByte = 0x47, this.packetLength = 188});

  @override
  bool get isRandomAccessSafe => false;
}

final class AesCtrOp extends TransformOp {
  final Uint8List key; // 16 bytes
  final Uint8List iv; // 16 bytes
  const AesCtrOp(this.key, this.iv);

  @override
  bool get isRandomAccessSafe => true;
}

final class AesCbcOp extends TransformOp {
  final Uint8List key; // 16 bytes
  final Uint8List iv; // 16 bytes
  final bool pkcs7Pad;
  const AesCbcOp(this.key, this.iv, {this.pkcs7Pad = true});

  @override
  bool get isRandomAccessSafe => false;
}

final class XorOp extends TransformOp {
  final Uint8List mask; // 1..4096 bytes
  const XorOp(this.mask);

  @override
  bool get isRandomAccessSafe => true;
}

final class WasmOp extends TransformOp {
  final String modulePath;
  final String exportFn;
  final Uint8List config;
  const WasmOp({
    required this.modulePath,
    this.exportFn = 'transform_chunk',
    required this.config,
  });

  @override
  bool get isRandomAccessSafe => false;
}

/// 会话级一次编译产出的不可变媒体变换执行计划
class MediaTransformPlan {
  static const int maxSkipPrefixBytes = 16384;
  static const int maxXorMaskBytes = 4096;
  static const int maxWasmModuleBytes = 4 * 1024 * 1024;
  static const Set<String> _allowedContentTypes = {
    'video/mp2t',
    'video/mp4',
    'video/webm',
    'video/x-flv',
    'audio/mpeg',
    'audio/mp4',
    'audio/aac',
    'audio/ogg',
    'audio/flac',
    'application/octet-stream',
    'application/vnd.apple.mpegurl',
  };

  final String slotId;
  final TransformBackend backend;
  final List<TransformOp> ops;
  final String? overrideContentType;

  const MediaTransformPlan({
    required this.slotId,
    required this.backend,
    required this.ops,
    this.overrideContentType,
  });

  /// 仅当全部算子均支持按字节偏移随机访问时为 true
  bool get supportsRandomAccess =>
      ops.isNotEmpty && ops.every((op) => op.isRandomAccessSafe);

  /// 若算子链仅包含单个（或前置）SkipPrefix，则返回累计跳过字节数用于 Range 改写
  int get leadingSkipBytes {
    var total = 0;
    for (final op in ops) {
      if (op is SkipPrefixOp) {
        total += op.byteCount;
      } else {
        break;
      }
    }
    return total;
  }

  /// 校验并从声明式 JSON 解析执行计划；任何非法字段直接返回 null（fail-open）
  static MediaTransformPlan? tryParseJson(
    String slotId,
    Map<String, dynamic> json, {
    TransformBackend backend = TransformBackend.native,
  }) {
    final ops = <TransformOp>[];

    // 兼容两种格式：1) ops 数组；2) 扁平声明字段
    final rawOps = json['ops'];
    if (rawOps is List && rawOps.isNotEmpty) {
      for (final item in rawOps) {
        if (item is! Map) return null;
        final parsed = _parseSingleOp(Map<String, dynamic>.from(item));
        if (parsed == null) return null;
        ops.add(parsed);
      }
    } else {
      final flat = _parseFlatOps(json);
      if (flat == null || flat.isEmpty) return null;
      ops.addAll(flat);
    }

    final rawMime = json['contentType']?.toString().split(';').first.trim().toLowerCase();
    final safeMime = (rawMime != null && _allowedContentTypes.contains(rawMime)) ? rawMime : null;
    return MediaTransformPlan(
      slotId: slotId,
      backend: backend,
      ops: List.unmodifiable(ops),
      overrideContentType: safeMime,
    );
  }

  static TransformOp? _parseSingleOp(Map<String, dynamic> map) {
    final type = (map['type'] ?? '').toString().trim().toLowerCase();
    switch (type) {
      case 'skipprefix':
      case 'skip_prefix':
        final n = int.tryParse('${map['byteCount'] ?? map['bytes'] ?? 0}') ?? -1;
        if (n < 0 || n > maxSkipPrefixBytes) return null;
        return SkipPrefixOp(n);
      case 'syncalign':
      case 'sync_align':
        final sync = int.tryParse('${map['syncByte'] ?? 0x47}') ?? 0x47;
        final len = int.tryParse('${map['packetLength'] ?? 188}') ?? 188;
        if (len < 16 || len > 4096) return null;
        return SyncAlignOp(syncByte: sync & 0xFF, packetLength: len);
      case 'aes-128-ctr':
      case 'aes128ctr':
        final key = _parseHex16(map['keyHex']?.toString());
        if (key == null) return null;
        final iv = _parseIv16(map['ivHex']?.toString());
        if (iv == null) return null;
        return AesCtrOp(key, iv);
      case 'aes-128-cbc':
      case 'aes128cbc':
        final key = _parseHex16(map['keyHex']?.toString());
        if (key == null) return null;
        final iv = _parseIv16(map['ivHex']?.toString());
        if (iv == null) return null;
        final pad = (map['padding'] ?? 'pkcs7').toString().toLowerCase() != 'none';
        return AesCbcOp(key, iv, pkcs7Pad: pad);
      case 'xor':
        final mask = HikerWebProxyService.hexToBytes(map['maskHex']?.toString() ?? '');
        if (mask.isEmpty || mask.length > maxXorMaskBytes) return null;
        return XorOp(mask);
      default:
        return null;
    }
  }

  static List<TransformOp>? _parseFlatOps(Map<String, dynamic> json) {
    final ops = <TransformOp>[];
    final skip = int.tryParse('${json['stripPrefixBytes'] ?? 0}') ?? -1;
    if (skip < 0 || skip > maxSkipPrefixBytes) return null;
    if (skip > 0) ops.add(SkipPrefixOp(skip));
    if (json['alignSyncByte'] == true) ops.add(const SyncAlignOp());

    final cipher = (json['cipher'] ?? 'none').toString().trim().toLowerCase();
    if (cipher == 'aes-128-ctr' || cipher == 'aes128ctr') {
      final key = _parseHex16(json['keyHex']?.toString());
      final iv = _parseIv16(json['ivHex']?.toString());
      if (key == null || iv == null) return null;
      ops.add(AesCtrOp(key, iv));
    } else if (cipher == 'aes-128-cbc' || cipher == 'aes128cbc') {
      final key = _parseHex16(json['keyHex']?.toString());
      final iv = _parseIv16(json['ivHex']?.toString());
      if (key == null || iv == null) return null;
      final pad = (json['padding'] ?? 'pkcs7').toString().toLowerCase() != 'none';
      ops.add(AesCbcOp(key, iv, pkcs7Pad: pad));
    } else if (cipher == 'xor') {
      final mask = HikerWebProxyService.hexToBytes(json['maskHex']?.toString() ?? '');
      if (mask.isEmpty || mask.length > maxXorMaskBytes) return null;
      ops.add(XorOp(mask));
    } else if (cipher != 'none' && cipher.isNotEmpty) {
      return null;
    }
    return ops;
  }

  static Uint8List? _parseHex16(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final clean = raw.trim().replaceFirst(RegExp(r'^0x', caseSensitive: false), '');
    if (!RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(clean)) return null;
    return HikerWebProxyService.hexToBytes(clean);
  }

  static Uint8List? _parseIv16(String? raw) {
    if (raw == null || raw.trim().isEmpty) return Uint8List(16);
    return _parseHex16(raw);
  }
}

/// 规则级静态插槽绑定表（让存量老规则零改代码即可启用媒体管线插槽）
class MediaPipelineBindingStore extends ChangeNotifier {
  MediaPipelineBindingStore._();
  static final MediaPipelineBindingStore instance = MediaPipelineBindingStore._();

  final Map<String, String> _bindingsByRuleTitle = {};

  String? lookupForRule(String? ruleTitle) {
    final key = (ruleTitle ?? '').trim();
    if (key.isEmpty) return null;
    return _bindingsByRuleTitle[key];
  }

  void bindRule(String ruleTitle, String? slotId) {
    final key = ruleTitle.trim();
    if (key.isEmpty) return;
    final val = (slotId ?? '').trim();
    if (val.isEmpty) {
      if (_bindingsByRuleTitle.remove(key) != null) notifyListeners();
    } else if (_bindingsByRuleTitle[key] != val) {
      _bindingsByRuleTitle[key] = val;
      notifyListeners();
    }
  }

  void clear() {
    if (_bindingsByRuleTitle.isNotEmpty) {
      _bindingsByRuleTitle.clear();
      notifyListeners();
    }
  }
}
