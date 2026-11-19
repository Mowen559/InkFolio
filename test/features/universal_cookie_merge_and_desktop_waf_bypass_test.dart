import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/network/hybrid_cookie_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Universal Cookie Augmentation & Merging Tests', () {
    test('mergeCookies: 保留显式凭证并自动增量补齐系统放行盾凭证', () {
      const ambientCookie =
          'PHPSESSID=system_old_sess; captcha_login_sign=signed_token_12345; ym_iscookie=1';
      const ruleExplicitCookie = 'PHPSESSID=rule_custom_sess';

      final merged = HybridCookieBridge.mergeCookies(ambientCookie, ruleExplicitCookie);

      // 1. 同名 PHPSESSID 必须以规则显式指定的为准
      expect(merged, contains('PHPSESSID=rule_custom_sess'));
      expect(merged, isNot(contains('PHPSESSID=system_old_sess')));

      // 2. 规则未指定的放行签名与标记必须自动增量补充
      expect(merged, contains('captcha_login_sign=signed_token_12345'));
      expect(merged, contains('ym_iscookie=1'));
    });

    test('mergeCookies: Cloudflare 5秒盾 cf_clearance 与 __cf_bm 自动增量继承', () {
      const ambientCookie = 'cf_clearance=cleared_token_999; __cf_bm=bm_token_888';
      const ruleExplicitCookie = 'user_pref=dark_mode; session_id=local_id';

      final merged = HybridCookieBridge.mergeCookies(ambientCookie, ruleExplicitCookie);

      expect(merged, contains('cf_clearance=cleared_token_999'));
      expect(merged, contains('__cf_bm=bm_token_888'));
      expect(merged, contains('user_pref=dark_mode'));
      expect(merged, contains('session_id=local_id'));
    });

    test('mergeCookies: 边界情况与空串防崩溃测试', () {
      expect(HybridCookieBridge.mergeCookies('', 'key=value'), equals('key=value'));
      expect(HybridCookieBridge.mergeCookies('key=value', ''), equals('key=value'));
      expect(HybridCookieBridge.mergeCookies('', ''), equals(''));
      expect(
        HybridCookieBridge.mergeCookies('path=/; domain=.site.com', 'k=v'),
        equals('k=v'),
      );
    });

    test('Strict Shield Pass Token Verification: 杜绝普通的 PHPSESSID / session 误判过盾', () {
      final strictPassTokens = ['cf_clearance', '__cf_bm', 'verify_back_url', 'captcha_login_sign'];

      bool isPassToken(String cookieName) {
        return strictPassTokens.any((t) => cookieName.contains(t));
      }

      // 普通会话标识绝不能视为通过了安全盾
      expect(isPassToken('PHPSESSID'), isFalse);
      expect(isPassToken('session'), isFalse);
      expect(isPassToken('jsessionid'), isFalse);
      expect(isPassToken('sid'), isFalse);

      // 真实过盾凭证必须能够被精准命中
      expect(isPassToken('cf_clearance'), isTrue);
      expect(isPassToken('__cf_bm'), isTrue);
      expect(isPassToken('verify_back_url'), isTrue);
      expect(isPassToken('captcha_login_sign'), isTrue);
    });
  });
}
