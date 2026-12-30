import 'dart:convert';
import 'dart:typed_data';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:pointycastle/export.dart' as pc;

/// DeepPage DSL `rsaSign` 与 `mediaTransform` 纯计算算子实现（Worker Isolate 安全，对齐 `@deepcloud/deep-page-dsl`）
class DslCryptoTransformHelper {
  DslCryptoTransformHelper._();

  static dynamic runRsaSign(dynamic inputData, Map<String, dynamic> step) {
    final field = step['inputField']?.toString().trim() ?? '';
    final effective = (field.isNotEmpty && inputData is Map)
        ? inputData[field]
        : inputData;
    final rawStr =
        effective is String ? effective : jsonEncode(effective ?? '');
    final rawKey = step['privateKey']?.toString().trim() ?? '';
    if (rawKey.isEmpty) {
      throw ArgumentError('rsaSign 缺少 privateKey');
    }

    final pem = _normalizePrivatePem(rawKey);
    final parsedKey = enc.RSAKeyParser().parse(pem);
    if (parsedKey is! pc.RSAPrivateKey) {
      throw ArgumentError('rsaSign 需要合法的 RSA 私钥 PEM');
    }

    final algo = (step['algorithm']?.toString() ?? 'RSA-SHA256')
        .trim()
        .toUpperCase();
    final signer = _buildRsaSigner(algo);
    signer.init(true, pc.PrivateKeyParameter<pc.RSAPrivateKey>(parsedKey));
    final sig = signer.generateSignature(Uint8List.fromList(utf8.encode(rawStr)));
    final outEnc =
        (step['outputEncoding']?.toString() ?? 'base64').trim().toLowerCase();
    return outEnc == 'hex'
        ? _bytesToHex(sig.bytes)
        : base64.encode(sig.bytes);
  }

  static dynamic runMediaTransform(dynamic inputData, Map<String, dynamic> step) {
    final field = step['inputField']?.toString().trim() ?? '';
    final effective = (field.isNotEmpty && inputData is Map)
        ? inputData[field]
        : inputData;
    final inEnc =
        (step['inputEncoding']?.toString() ?? 'utf8').trim().toLowerCase();
    Uint8List bytes;
    if (effective is Uint8List) {
      bytes = Uint8List.fromList(effective);
    } else if (effective is List<int>) {
      bytes = Uint8List.fromList(effective);
    } else {
      final rawStr =
          effective is String ? effective : jsonEncode(effective ?? '');
      if (inEnc == 'base64') {
        bytes = Uint8List.fromList(base64.decode(rawStr.trim()));
      } else if (inEnc == 'hex') {
        bytes = _hexToBytes(rawStr.trim());
      } else {
        bytes = Uint8List.fromList(utf8.encode(rawStr));
      }
    }

    final offset = int.tryParse('${step['offset'] ?? 0}') ?? 0;
    final sliced = offset > 0
        ? (offset >= bytes.length ? Uint8List(0) : bytes.sublist(offset))
        : bytes;

    Uint8List transformed = sliced;
    if (step.containsKey('xorKey') && step['xorKey'] != null) {
      final xorByte = (int.tryParse('${step['xorKey']}') ?? 0) & 0xff;
      transformed = Uint8List(sliced.length);
      for (var i = 0; i < sliced.length; i++) {
        transformed[i] = sliced[i] ^ xorByte;
      }
    }

    final outEnc =
        (step['outputEncoding']?.toString() ?? 'base64').trim().toLowerCase();
    if (outEnc == 'hex') return _bytesToHex(transformed);
    if (outEnc == 'utf8') return utf8.decode(transformed, allowMalformed: true);
    return base64.encode(transformed);
  }

  static pc.RSASigner _buildRsaSigner(String upperAlgo) {
    if (upperAlgo.contains('SHA512') || upperAlgo.contains('SHA-512')) {
      return pc.RSASigner(pc.SHA512Digest(), '0609608648016503040203');
    }
    if (upperAlgo.contains('SHA384') || upperAlgo.contains('SHA-384')) {
      return pc.RSASigner(pc.SHA384Digest(), '0609608648016503040202');
    }
    if (upperAlgo.contains('SHA1') || upperAlgo.contains('SHA-1')) {
      return pc.RSASigner(pc.SHA1Digest(), '06052b0e03021a');
    }
    if (upperAlgo.contains('MD5')) {
      return pc.RSASigner(pc.MD5Digest(), '06082a864886f70d0205');
    }
    return pc.RSASigner(pc.SHA256Digest(), '0609608648016503040201');
  }

  static String _normalizePrivatePem(String rawKey) {
    if (rawKey.contains('-----BEGIN ')) return rawKey;
    final cleaned = rawKey.replaceAll(RegExp(r'\s+'), '');
    final lines = RegExp(r'.{1,64}')
        .allMatches(cleaned)
        .map((m) => m.group(0)!)
        .join('\n');
    return '-----BEGIN PRIVATE KEY-----\n$lines\n-----END PRIVATE KEY-----';
  }

  static String _bytesToHex(Uint8List bytes) {
    final sb = StringBuffer();
    for (final b in bytes) {
      sb.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return sb.toString();
  }

  static Uint8List _hexToBytes(String hex) {
    final clean = hex.replaceAll(RegExp(r'\s+'), '');
    if (clean.length.isOdd) return Uint8List(0);
    final out = Uint8List(clean.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }
}
