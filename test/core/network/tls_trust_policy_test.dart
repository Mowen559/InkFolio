import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_client/core/network/tls_trust_policy.dart';

void main() {
  setUp(() {
    TlsTrustPolicy.resetExtraProtectedHostsForTesting();
  });

  test('blocks insecure TLS by default for all hosts', () {
    expect(TlsTrustPolicy.shouldAllowInsecureHost('example-rule.test'), isFalse);
    expect(TlsTrustPolicy.shouldAllowInsecureHost('api.github.com'), isFalse);
  });

  test('hard-denies protected domains even when third-party flag is enabled', () {
    for (final host in [
      'github.com',
      'api.github.com',
      'raw.githubusercontent.com',
      'feedback.example.workers.dev',
      'mowen.mcccd.cc.cd',
      'drive.quark.cn',
      'api.alipan.com',
      'open.aliyundrive.com',
      'pan.uc.cn',
    ]) {
      expect(
        TlsTrustPolicy.shouldAllowInsecureHost(host, allowThirdPartyRuleHost: true),
        isFalse,
        reason: 'Protected host $host must never bypass TLS verification',
      );
    }
  });

  test('allows dynamic backend host protection and permits non-protected rule hosts', () {
    TlsTrustPolicy.registerProtectedHost('https://api.my-deepcloud.internal:8443/v1');
    expect(
      TlsTrustPolicy.shouldAllowInsecureHost(
        'api.my-deepcloud.internal',
        allowThirdPartyRuleHost: true,
      ),
      isFalse,
    );
    expect(
      TlsTrustPolicy.shouldAllowInsecureHost(
        'vod.thirdparty-sample.example',
        allowThirdPartyRuleHost: true,
      ),
      isTrue,
    );
  });
}
