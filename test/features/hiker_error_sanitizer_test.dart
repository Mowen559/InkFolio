import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/util/hiker_error_sanitizer.dart';

void main() {
  group('HikerErrorSanitizer 敏感信息脱敏防御测试', () {
    test('包含 evalPrivateJS / aesDecode / 密钥信息时被完全抹除并脱敏', () {
      const rawError = 'TypeError: evalPrivateJS is not a function at hk6666666109 (line 12)';
      final sanitized = HikerErrorSanitizer.sanitize(rawError);
      expect(sanitized, equals('组件加载异常，请尝试切换线路或刷新'));
      expect(sanitized.contains('evalPrivateJS'), isFalse);
      expect(sanitized.contains('hk6666666109'), isFalse);
    });

    test('长 Base64 密文与 Hex 密钥被自动替换为星号', () {
      const rawError = 'Decrypt failed for payload: aGs2NjY2NjY2MTA5MTIzNDU2Nzg5MGtra2s= with key 0123456789abcdef0123456789abcdef';
      final sanitized = HikerErrorSanitizer.sanitize(rawError);
      expect(sanitized.contains('aGs2NjY2NjY2MTA5MTIzNDU2Nzg5MGtra2s='), isFalse);
      expect(sanitized.contains('0123456789abcdef0123456789abcdef'), isFalse);
      expect(sanitized.contains('***'), isTrue);
    });

    test('代码段与多行堆栈追踪被安全清洗', () {
      const rawError = '''
Error: Failed at
    at u (app://-/_next/static/chunks/1526.js:1:15555)
    at tG (app://-/_next/static/chunks/page.js:1209:36792)
''';
      final sanitized = HikerErrorSanitizer.sanitize(rawError);
      expect(sanitized.contains('.js:'), isFalse);
      expect(sanitized.contains('15555'), isFalse);
    });

    test('常见底层网络或格式异常转换为用户友好提示', () {
      expect(
        HikerErrorSanitizer.sanitize('TimeoutException after 0:00:10.000000'),
        equals('数据获取超时，请检查网络连接'),
      );
      expect(
        HikerErrorSanitizer.sanitize('SocketException: Failed host lookup: "example.com"'),
        equals('网络连接异常，无法访问目标站点'),
      );
    });
  });
}
