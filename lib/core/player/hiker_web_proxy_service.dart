import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'm3u8_cleaner_service.dart';

/// 单条海阔本地流媒体代理改写规则（对齐 V8.81 addWebProxyRule）
class HikerWebProxyRule {
  final String id;
  final String pattern;
  final bool png2Ts;
  final Map<String, String> headers;
  final String rewrite;

  const HikerWebProxyRule({
    required this.id,
    required this.pattern,
    this.png2Ts = false,
    this.headers = const {},
    this.rewrite = '',
  });
}

/// 海阔流媒体反爬与工具引擎（png2Ts 伪装图片切片剥头 / WebProxyRule / 畸形 JSON 修复 / Hex 编解码）
class HikerWebProxyService {
  HikerWebProxyService._();
  static final HikerWebProxyService instance = HikerWebProxyService._();

  static const int tsSyncByte = 0x47;
  static const int tsPacketSize = 188;
  static const int _maxProbeBytes = 65536;
  static const List<int> _pngIend = [0x49, 0x45, 0x4e, 0x44];

  final Map<String, HikerWebProxyRule> _rules = {};

  /// 剥离伪装 PNG/JPG/GIF/BMP 文件头，还原真实 MPEG-TS 字节流
  static Uint8List stripFakeImageHeaderToTs(Uint8List bytes) {
    if (bytes.length < tsPacketSize) return bytes;
    final limit = (bytes.length - tsPacketSize) < _maxProbeBytes
        ? (bytes.length - tsPacketSize)
        : _maxProbeBytes;

    // 1. 连续 2~3 个 188 字节步进 0x47 同步包强校验
    for (int i = 0; i <= limit; i++) {
      if (bytes[i] != tsSyncByte) continue;
      final hasSecond =
          i + tsPacketSize < bytes.length && bytes[i + tsPacketSize] == tsSyncByte;
      if (!hasSecond) continue;
      final hasThirdSlot = i + tsPacketSize * 2 < bytes.length;
      if (!hasThirdSlot || bytes[i + tsPacketSize * 2] == tsSyncByte) {
        return i == 0 ? bytes : Uint8List.sublistView(bytes, i);
      }
    }

    // 2. 回退：定位 PNG IEND 结束块之后的首个 0x47 同步字节
    final iendIdx = _indexOfSequence(bytes, _pngIend);
    if (iendIdx != -1) {
      final start = (iendIdx + 8) < bytes.length ? (iendIdx + 8) : bytes.length;
      for (int i = start; i < bytes.length; i++) {
        if (bytes[i] == tsSyncByte) {
          return Uint8List.sublistView(bytes, i);
        }
      }
    }
    return bytes;
  }

  /// 支持 JS 侧传入 Hex 或 Base64 字符串执行 png2Ts 剥头，并按相同编码返回
  static String png2TsEncoded(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final isHex = RegExp(r'^[0-9a-fA-F]+$').hasMatch(trimmed) &&
        trimmed.length.isEven &&
        trimmed.length >= 16;
    final inputBytes = isHex ? hexToBytes(trimmed) : _safeBase64Decode(trimmed);
    if (inputBytes.isEmpty) return '';
    final stripped = stripFakeImageHeaderToTs(inputBytes);
    return isHex ? bytesToHex(stripped) : base64Encode(stripped);
  }

  /// Hex 字符串转字节数组
  static Uint8List hexToBytes(String hex) {
    final clean = hex.replaceAll(RegExp(r'[^0-9a-fA-F]'), '');
    if (clean.length < 2) return Uint8List(0);
    final len = clean.length ~/ 2;
    final out = Uint8List(len);
    for (int i = 0; i < len; i++) {
      out[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }

  /// Hex 字符串转 Base64
  static String hexToBase64(String hex) {
    final bytes = hexToBytes(hex);
    return bytes.isEmpty ? '' : base64Encode(bytes);
  }

  static String bytesToHex(List<int> bytes) {
    final sb = StringBuffer();
    for (final b in bytes) {
      sb.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return sb.toString();
  }

  /// 容错修复海阔规则中常见的非标准 JSON（尾逗号、单引号、未加引号键、控制字符）
  static String toCorrectJsonString(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return '';
    try {
      return jsonEncode(jsonDecode(text));
    } catch (_) {}

    var fixed = text
        .replaceFirst('\uFEFF', '')
        .replaceAllMapped(RegExp(r',\s*([}\]])'), (m) => m.group(1)!)
        .replaceAllMapped(
          RegExp(r'([{,]\s*)([A-Za-z_$][\w$]*)(\s*:)'),
          (m) => '${m.group(1)}"${m.group(2)}"${m.group(3)}',
        )
        .replaceAllMapped(
          RegExp(r":\s*'((?:\\'|[^'])*)'"),
          (m) => ':"${m.group(1)!.replaceAll(r"\'", "'").replaceAll('"', r'\"')}"',
        )
        .replaceAllMapped(
          RegExp(r"([\[,]\s*)'((?:\\'|[^'])*)'"),
          (m) => '${m.group(1)}"${m.group(2)!.replaceAll(r"\'", "'").replaceAll('"', r'\"')}"',
        )
        .replaceAll(RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f]'), ' ');

    try {
      return jsonEncode(jsonDecode(fixed));
    } catch (_) {
      return fixed;
    }
  }

  /// 沙箱安全文件/目录递归拷贝
  static bool copyFilesSafe(String srcPath, String dstPath, {String? sandboxRoot}) {
    if (srcPath.trim().isEmpty || dstPath.trim().isEmpty) return false;
    final resolvedSrc = p.normalize(p.absolute(srcPath));
    final resolvedDst = p.normalize(p.absolute(dstPath));
    if (sandboxRoot != null && sandboxRoot.trim().isNotEmpty) {
      final root = p.normalize(p.absolute(sandboxRoot));
      if (!p.isWithin(root, resolvedSrc) && resolvedSrc != root) return false;
      if (!p.isWithin(root, resolvedDst) && resolvedDst != root) return false;
    }

    final srcType = FileSystemEntity.typeSync(resolvedSrc);
    if (srcType == FileSystemEntityType.notFound) return false;
    if (srcType == FileSystemEntityType.directory) {
      final dstDir = Directory(resolvedDst)..createSync(recursive: true);
      for (final entity in Directory(resolvedSrc).listSync()) {
        final name = p.basename(entity.path);
        copyFilesSafe(entity.path, p.join(dstDir.path, name), sandboxRoot: sandboxRoot);
      }
      return true;
    }
    File(resolvedDst).parent.createSync(recursive: true);
    File(resolvedSrc).copySync(resolvedDst);
    return true;
  }

  /// 注册或刷新一条本地代理规则
  String addRule(String ruleId, dynamic config) {
    final id = ruleId.trim().isEmpty
        ? 'rule_${DateTime.now().millisecondsSinceEpoch}'
        : ruleId.trim();
    HikerWebProxyRule rule;
    if (config is Map) {
      final headers = <String, String>{};
      if (config['headers'] is Map) {
        (config['headers'] as Map).forEach((k, v) {
          headers[k.toString()] = v.toString();
        });
      }
      rule = HikerWebProxyRule(
        id: id,
        pattern: (config['pattern'] ?? config['url'] ?? '').toString(),
        png2Ts: config['png2Ts'] == true || config['stripPngHeader'] == true,
        headers: headers,
        rewrite: config['rewrite']?.toString() ?? '',
      );
    } else {
      rule = HikerWebProxyRule(id: id, pattern: config?.toString() ?? '');
    }
    _rules[id] = rule;
    return id;
  }

  String refreshRule(String ruleId, dynamic config) => addRule(ruleId, config);

  bool removeRule(String ruleId) => _rules.remove(ruleId.trim()) != null;

  List<HikerWebProxyRule> get rules => _rules.values.toList(growable: false);

  HikerWebProxyRule? matchUrl(String targetUrl) {
    if (targetUrl.isEmpty) return null;
    for (final rule in _rules.values) {
      if (rule.pattern.isEmpty) continue;
      if (targetUrl.contains(rule.pattern)) return rule;
      try {
        if (RegExp(rule.pattern, caseSensitive: false).hasMatch(targetUrl)) {
          return rule;
        }
      } catch (_) {}
    }
    return null;
  }

  void clearM3u8Cache() {
    M3u8CleanerService.instance.clear();
  }

  void clearAll() {
    _rules.clear();
    M3u8CleanerService.instance.clear();
  }

  static int _indexOfSequence(Uint8List data, List<int> seq) {
    for (int i = 0; i <= data.length - seq.length; i++) {
      bool ok = true;
      for (int j = 0; j < seq.length; j++) {
        if (data[i + j] != seq[j]) {
          ok = false;
          break;
        }
      }
      if (ok) return i;
    }
    return -1;
  }

  static Uint8List _safeBase64Decode(String value) {
    try {
      return base64Decode(value);
    } catch (_) {
      return Uint8List(0);
    }
  }
}
