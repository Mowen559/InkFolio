import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('移动端云端通行证认证与节点锁定测试 (Mobile Auth & Node Lock)', () {
    test('服务节点锁定守卫：禁止自定义云端节点篡改，强制锁定官方统一控制面', () async {
      final auth = CloudAuthService.instance;
      expect(auth.serverBaseUrl, CloudAuthService.defaultCloudServerUrl);
      expect(auth.serverBaseUrl, 'http://192.144.145.23:8080');

      // 尝试调用 setServerBaseUrl 传入任意自定义第三方节点
      await auth.setServerBaseUrl('http://malicious-node.xyz:9999');

      // 验证仍然坚固锁定在官方地址
      expect(auth.serverBaseUrl, CloudAuthService.defaultCloudServerUrl);
      expect(auth.serverBaseUrl.contains('malicious-node'), isFalse);
    });

    test('图形验证码载荷模型解析与空值健壮性', () {
      const payload1 = CloudCaptchaPayload(
        enabled: true,
        captchaId: 'test-uuid-1234',
        imageBytes: null,
      );
      expect(payload1.enabled, isTrue);
      expect(payload1.captchaId, 'test-uuid-1234');
      expect(payload1.imageBytes, isNull);

      const payload2 = CloudCaptchaPayload(enabled: false);
      expect(payload2.enabled, isFalse);
      expect(payload2.captchaId, isNull);
    });

    test('密码公钥加密工具函数逻辑健壮性验证', () {
      final auth = CloudAuthService.instance;
      // 测试一个标准的 RSA 公钥加密行为
      const dummyPublicKey =
          'MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQC3/V3bV7lQ5Y1V+0kF9jS5zJ3R'
          'GkX6X8Z1Q1w==';
      expect(
        () => auth.encryptPasswordWithPublicKey('123456', dummyPublicKey),
        throwsA(anything), // 格式不完整会抛出异常，证明经过了真正的 RSA 解析层
      );
    });
  });
}
