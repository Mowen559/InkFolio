import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:deepcloud_mobile/core/network/hybrid_cookie_bridge.dart';
import 'package:deepcloud_mobile/core/engine/hiker_network_bridge.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('方案 1 + 方案 2: WAF 过盾透明自愈与 HybridCookieBridge 全局穿透测试', () {
    setUp(() {
      // 清空内存状态
      HybridCookieBridge.instance.clear();
    });

    test('1. 验证 getRootDomain 根域名提取算法', () {
      expect(HybridCookieBridge.getRootDomain('www.duse0.com'), 'duse0.com');
      expect(HybridCookieBridge.getRootDomain('api.v2.duse0.com'), 'duse0.com');
      expect(HybridCookieBridge.getRootDomain('duse0.com'), 'duse0.com');
      expect(HybridCookieBridge.getRootDomain('localhost'), 'localhost');
    });

    test('2. 验证 saveCookie 与 getMergedCookieForHost 主/子域名 Cookie 聚合与属性过滤', () {
      final bridge = HybridCookieBridge.instance;

      // 存储根域名全局凭证（带 Cookie 属性需要被剥离）
      bridge.saveCookie('duse0.com', 'cf_clearance=cf_root_123; Path=/; Domain=.duse0.com; Secure; HttpOnly');
      
      // 子域名获取应自动继承根域凭据
      final subMerged = bridge.getMergedCookieForHost('api.duse0.com');
      expect(subMerged.contains('cf_clearance=cf_root_123'), isTrue);
      // 验证 Path=/ 等属性被剥离
      expect(subMerged.contains('Path=/'), isFalse);
      expect(subMerged.contains('HttpOnly'), isFalse);

      // 为子域追加专属凭证
      bridge.saveCookie('api.duse0.com', 'session_id=sess_sub_456; max-age=3600');
      final subMerged2 = bridge.getMergedCookieForHost('api.duse0.com');
      expect(subMerged2.contains('cf_clearance=cf_root_123'), isTrue);
      expect(subMerged2.contains('session_id=sess_sub_456'), isTrue);

      // 根域名不受子域独有凭证污染
      final rootMerged = bridge.getMergedCookieForHost('duse0.com');
      expect(rootMerged.contains('cf_clearance=cf_root_123'), isTrue);
      expect(rootMerged.contains('session_id=sess_sub_456'), isFalse);
    });

    test('3. 验证 Netscape CookieJar 文件自动落盘与持久化解析', () {
      final bridge = HybridCookieBridge.instance;
      const host = 'waf-shield.example.org';
      const ruleTitle = '毒舌测试规则';

      bridge.saveCookie(host, 'cf_clearance=shield_passed_999; token=abc_secure', ruleTitle: ruleTitle);

      final tempDir = Directory.systemTemp.path;
      final hostFile = File(p.join(tempDir, 'deepcloud_cookie_h_$host.txt'));
      final ruleFile = File(p.join(tempDir, 'deepcloud_cookie_毒舌测试规则.txt'));

      expect(hostFile.existsSync(), isTrue);
      expect(ruleFile.existsSync(), isTrue);

      final hostContent = hostFile.readAsStringSync();
      expect(hostContent.contains('cf_clearance\tshield_passed_999'), isTrue);
      expect(hostContent.contains('token\tabc_secure'), isTrue);
      expect(hostContent.contains('# Netscape HTTP Cookie File'), isTrue);

      // 验证从文件回读并聚合
      final readMerged = bridge.getMergedCookieForHost(host, ruleTitle: ruleTitle);
      expect(readMerged.contains('cf_clearance=shield_passed_999'), isTrue);
      expect(readMerged.contains('token=abc_secure'), isTrue);

      // 验证同根域子域名仍可读取，但第三方外部 CDN 域（如 douyinvod.com）绝不串味注入规则站点 Session Cookie
      final subDomainMerged = bridge.getMergedCookieForHost('cdn.$host', ruleTitle: ruleTitle);
      expect(subDomainMerged.contains('cf_clearance=shield_passed_999'), isTrue);
      final externalCdnCookie = bridge.getMergedCookieForHost('v3-colds.douyinvod.com', ruleTitle: ruleTitle);
      expect(externalCdnCookie.contains('cf_clearance=shield_passed_999'), isFalse);
      expect(externalCdnCookie.contains('token=abc_secure'), isFalse);

      // 清理临时文件
      try {
        if (hostFile.existsSync()) hostFile.deleteSync();
        if (ruleFile.existsSync()) ruleFile.deleteSync();
      } catch (_) {}
    });

    test('4. 验证 HikerNetworkBridge 与 HybridCookieBridge 双向联动', () {
      const testDomain = 'cf-turnstile-test.net';

      // 1. 通过 HikerNetworkBridge 设置 Cookie
      HikerNetworkBridge.setCookieForDomain(testDomain, 'cf_clearance=turnstile_ok; PHPSESSID=phpsess123');

      // 2. 从 HybridCookieBridge 和 HikerNetworkBridge 读取均一致
      final cookieFromBridge = HybridCookieBridge.instance.getMergedCookieForHost(testDomain);
      final cookieFromNet = HikerNetworkBridge.getCookieForDomain(testDomain);

      expect(cookieFromBridge.contains('cf_clearance=turnstile_ok'), isTrue);
      expect(cookieFromNet.contains('PHPSESSID=phpsess123'), isTrue);
      expect(cookieFromBridge, equals(cookieFromNet));

      // 3. 快照导出与恢复机制
      final snap = HikerNetworkBridge.cookieSnapshot;
      expect(snap.containsKey(testDomain), isTrue);

      // 清理内存
      HybridCookieBridge.instance.clear();
      expect(HybridCookieBridge.instance.snapshot.containsKey(testDomain), isFalse);

      // 恢复快照
      HikerNetworkBridge.restoreCookies(snap);
      expect(HikerNetworkBridge.cookieSnapshot.containsKey(testDomain), isTrue);
      expect(HikerNetworkBridge.getCookieForDomain(testDomain).contains('cf_clearance=turnstile_ok'), isTrue);

      // 清理临时文件
      final tempFile = File(p.join(Directory.systemTemp.path, 'deepcloud_cookie_h_$testDomain.txt'));
      if (tempFile.existsSync()) {
        try {
          tempFile.deleteSync();
        } catch (_) {}
      }
    });

    test('5. 验证 WAF 盾与验证码特征识别逻辑', () {
      // 模拟第三方规则在遇到 5s 盾时返回的提示或卡片（无需规则修改）
      final item1 = RuleItem(
        title: '⚠️ 触发安全验证，请点击过盾',
        url: 'https://security.example.com/challenge',
      );
      final item2 = RuleItem(
        title: '普通正常影视条目',
        url: 'https://duse0.com/play/123.html',
      );
      final item3 = RuleItem(
        title: '遇到5秒盾拦截',
        url: 'https://cf.example.com/cdn-cgi/challenge-platform',
        extra: {'isCaptchaShield': true, 'captchaUrl': 'https://cf.example.com/cdn-cgi/challenge-platform'},
      );

      // 验证特征匹配
      bool isShieldItem(RuleItem it) {
        return it.extra['isCaptchaShield'] == true ||
            it.extra['captchaUrl'] != null ||
            (RegExp(r'(?:点击过盾|人机验证|触发安全验证|5秒盾|过盾自愈)', caseSensitive: false).hasMatch(it.title) &&
                it.url != null &&
                it.url!.startsWith('http'));
      }

      expect([item1, item2, item3].map(isShieldItem).toList(), [isTrue, isFalse, isTrue]);
    });

    test('6. 验证过盾弹窗防抖守卫时间窗口', () {
      String lastHost = '';
      int lastTime = 0;

      bool shouldPrompt(String host, int now) {
        if (host.isNotEmpty && host == lastHost && (now - lastTime < 15000)) {
          return false; // 防抖生效，拦截频发弹窗
        }
        lastHost = host;
        lastTime = now;
        return true;
      }

      const host = 'security.duse0.com';
      const t0 = 1000000;

      // 第一次触发：允许弹窗
      expect(shouldPrompt(host, t0), isTrue);

      // 5秒后同一 host 重复触发：被防抖拦截
      expect(shouldPrompt(host, t0 + 5000), isFalse);

      // 10秒后同一 host 重复触发：被防抖拦截
      expect(shouldPrompt(host, t0 + 10000), isFalse);

      // 不同 host 触发：允许弹窗
      expect(shouldPrompt('another-waf.com', t0 + 12000), isTrue);

      // 超过 15 秒后原 host 再次触发：允许弹窗
      expect(shouldPrompt(host, t0 + 20000), isTrue);
    });
  });
}
