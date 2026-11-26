import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/auth/device_proof_signer.dart';

String _buildTestJwt(Map<String, dynamic> claims) {
  final header = base64Url.encode(utf8.encode(jsonEncode({'alg': 'RS256', 'typ': 'JWT'}))).replaceAll('=', '');
  final payload = base64Url.encode(utf8.encode(jsonEncode(claims))).replaceAll('=', '');
  return '$header.$payload.fakesig';
}

void main() {
  group('DeviceProofSigner DPoP ECDSA P-256', () {
    setUp(() {
      DeviceProofSigner.instance.resetMemoryCache();
    });

    test('exports standard 91-byte X.509 SPKI DER Base64 P-256 public key', () async {
      final pubB64 = await DeviceProofSigner.instance.getPublicKeyBase64(persist: false);
      final bytes = base64Decode(pubB64);

      expect(bytes.length, 91);
      // X.509 SPKI SEQUENCE (0x30 0x59) + uncompressed EC point (0x04 at offset 26)
      expect(bytes[0], 0x30);
      expect(bytes[1], 0x59);
      expect(bytes[26], 0x04);
    });

    test('builds valid DPoP headers and verifiable DER signature for WebDAV sync request', () async {
      final token = _buildTestJwt({'sub': '1', 'jti': 'jti-abc-123', 'sid': 'sid-xyz-999'});
      final headers = await DeviceProofSigner.instance.buildAuthHeaders(
        method: 'GET',
        path: '/api/v1/media/sync/webdav?foo=1',
        accessToken: token,
        persist: false,
      );

      expect(headers['Authorization'], 'Bearer $token');
      expect(headers['X-Device-Public-Key'], isNotEmpty);
      expect(headers['X-Device-Timestamp'], matches(RegExp(r'^\d+$')));
      expect(headers['X-Device-Nonce'], hasLength(32));
      expect(headers['X-Device-Proof'], isNotEmpty);

      final canonical = 'GET\n/api/v1/media/sync/webdav\n'
          '${headers['X-Device-Timestamp']}\n'
          '${headers['X-Device-Nonce']}\n'
          'jti-abc-123';
      expect(
        DeviceProofSigner.instance.verifyPayloadBase64(canonical, headers['X-Device-Proof']!),
        isTrue,
      );
      expect(
        DeviceProofSigner.instance.verifyPayloadBase64('$canonical-tampered', headers['X-Device-Proof']!),
        isFalse,
      );
    });

    test('binds refresh path to sid claim instead of jti', () {
      final token = _buildTestJwt({'jti': 'jti-1', 'sid': 'sid-2'});
      expect(DeviceProofSigner.extractTokenBinding(token, '/api/v1/media/sync/webdav'), 'jti-1');
      expect(DeviceProofSigner.extractTokenBinding(token, '/api/v1/auth/refresh'), 'sid-2');
    });
  });
}
