import 'dart:convert';
import 'dart:io';
import 'package:deepcloud_mobile/core/browser/service/captcha_probe_scripts.dart';
import 'package:deepcloud_mobile/core/network/http_client.dart';
import 'package:deepcloud_mobile/core/network/hybrid_cookie_bridge.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/webview/embedded_webview_scripts.dart';
import 'package:deepcloud_mobile/presentation/components/webview/hiker_x5_bridge_script.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_shield_banner.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';

const String _domProbeHarness = r'''
const probeSrc = process.env.DC_DOM_PROBE;
function runCase(opts) {
  const selectors = new Set(opts.selectors || []);
  global.document = {
    title: opts.title || '',
    readyState: opts.readyState || 'complete',
    body: { innerText: opts.bodyText || '' },
    querySelector: (sel) => selectors.has(sel) ? { sel } : null,
  };
  return eval(probeSrc);
}
console.log(JSON.stringify({
  cfRunning: runCase({
    title: 'Just a moment...',
    bodyText: 'Checking your browser before accessing example.com. Verifying you are human...',
    selectors: ['.cf-turnstile'],
  }),
  cnWall: runCase({
    title: '站点访问保护',
    bodyText: '当前请求触发长亭雷池人机验证，请点击按钮完成安全检测后继续浏览，长度轻松超过八十个字符用于模拟真实国内防火墙页。',
  }),
  loadingSplash: runCase({
    title: 'Please wait',
    readyState: 'interactive',
    bodyText: 'Welcome to site, loading widgets asynchronously right now with plenty of text content.',
  }),
  realPage: runCase({
    title: '最新电影首页 - 测试站',
    readyState: 'complete',
    bodyText: '本周热门影片推荐列表：第一部精彩电影、第二部精彩剧集、第三部经典动漫、第四部高分纪录片、第五部科幻大片、第六部悬疑推理、第七部动作冒险、第八部温暖喜剧，欢迎点击进入详情页观看播放。',
  }),
  blocked403: runCase({
    title: '403 Forbidden',
    bodyText: '403 Forbidden nginx/1.24.0',
  }),
  cfTurnstileZh: runCase({
    title: '请稍候…',
    bodyText: 'www.wogg.net\n正在验证您是否是真人。这可能需要几秒钟时间。\n由 Cloudflare 提供的性能和安全服务',
    selectors: ['.cf-turnstile'],
  }),
}));
''';

const String _x5BridgeHarness = r'''
const envSrc = process.env.DC_ENV_SCRIPT;
const hookSrc = process.env.DC_HOOK_SCRIPT;
const calls = [];
global.window = {
  location: { href: 'https://www.example.test/' },
  addEventListener: () => {},
  URLSearchParams: URLSearchParams,
  flutter_inappwebview: {
    callHandler: (name, ...args) => {
      calls.push({ name, args });
      return Promise.resolve('');
    },
  },
};
global.document = { cookie: '_ga=GA1.1.123' };
global.navigator = {};
global.location = global.window.location;
eval(envSrc);
eval(hookSrc);
window.__dcNativeCookie = 'cf_clearance=clearance_xyz_999';
const cookie = window.fba.getCookie('https://www.example.test/');
const expr = window.$$$().lazyRule(() => { back(); });
window.fba.parseLazyRule(expr);
console.log(JSON.stringify({
  hasParseLazyRule: typeof window.fba.parseLazyRule === 'function',
  cookie,
  expr: String(expr),
  calls,
}));
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    HybridCookieBridge.instance.clear();
  });

  group('CaptchaProbeScripts 严格过盾判定状态机', () {
    test('__cf_bm 与挑战特征页必须继续等待，绝不提前误关', () {
      final cfBmOnly = CaptchaProbeScripts.evaluateClearanceVerdict(
        domState: {
          'passed': false,
          'isShield': true,
          'running': true,
          'readyState': 'complete',
          'isError': false,
          'errorType': '',
        },
        cookieNames: {'__cf_bm'},
        initialCookieNames: const {},
        currentUrl: 'https://www.example.test/',
        pageTitle: 'Just a moment...',
        elapsedSinceLoadMs: 3000,
      );
      expect(cfBmOnly.passed, isFalse);
      expect(cfBmOnly.blockedError, isNull);
    });

    test('旧 cf_clearance 遇到验证页/国内安全墙或加载未满驻留期均不放行', () {
      final staleCookieOnShield = CaptchaProbeScripts.evaluateClearanceVerdict(
        domState: {
          'passed': false,
          'isShield': true,
          'running': false,
          'readyState': 'complete',
          'isError': false,
          'errorType': '',
        },
        cookieNames: {'cf_clearance'},
        initialCookieNames: {'cf_clearance'},
        currentUrl: 'https://www.example.test/',
        pageTitle: '人机验证',
        elapsedSinceLoadMs: 4000,
      );
      expect(staleCookieOnShield.passed, isFalse);

      final earlyUnsettled = CaptchaProbeScripts.evaluateClearanceVerdict(
        domState: {
          'passed': true,
          'isShield': false,
          'running': false,
          'readyState': 'complete',
          'isError': false,
          'errorType': '',
        },
        cookieNames: {'_ga'},
        initialCookieNames: const {},
        currentUrl: 'https://www.example.test/',
        pageTitle: 'Loading...',
        elapsedSinceLoadMs: 800,
      );
      expect(earlyUnsettled.passed, isFalse);
    });

    test('新签发 cf_clearance 且验证页消失，或驻留期满的真实正文页准确放行', () {
      final newClearance = CaptchaProbeScripts.evaluateClearanceVerdict(
        domState: {
          'passed': true,
          'isShield': false,
          'running': false,
          'readyState': 'complete',
          'isError': false,
          'errorType': '',
        },
        cookieNames: {'_ga', 'cf_clearance'},
        initialCookieNames: {'_ga'},
        currentUrl: 'https://www.example.test/',
        pageTitle: '首页 - 测试站点',
        elapsedSinceLoadMs: 400,
      );
      expect(newClearance.passed, isTrue);

      final settledDomPass = CaptchaProbeScripts.evaluateClearanceVerdict(
        domState: {
          'passed': true,
          'isShield': false,
          'running': false,
          'readyState': 'complete',
          'isError': false,
          'errorType': '',
        },
        cookieNames: {'_ga'},
        initialCookieNames: const {},
        currentUrl: 'https://www.example.test/',
        pageTitle: '首页 - 测试站点',
        elapsedSinceLoadMs: 1800,
      );
      expect(settledDomPass.passed, isTrue);
    });

    test('domProbeJs 在 Node 下准确识别国内雷池/人机验证、半加载状态与 403 拦截', () async {
      final res = await Process.run(
        'node',
        ['-e', _domProbeHarness],
        environment: {'DC_DOM_PROBE': CaptchaProbeScripts.domProbeJs},
      );
      expect(res.exitCode, 0, reason: '${res.stderr}');
      final json = jsonDecode((res.stdout as String).trim()) as Map<String, dynamic>;
      expect(json['cfRunning']['passed'], isFalse);
      expect(json['cnWall']['isShield'], isTrue);
      expect(json['cnWall']['passed'], isFalse);
      expect(json['loadingSplash']['passed'], isFalse);
      expect(json['realPage']['passed'], isTrue);
      expect(json['blocked403']['isError'], isTrue);
      expect(json['blocked403']['errorType'], '403');
      expect(json['cfTurnstileZh']['isShield'], isTrue);
      expect(json['cfTurnstileZh']['isError'], isFalse);
      expect(json['cfTurnstileZh']['passed'], isFalse);
    });

    test('HTTP 403 携带 Cloudflare 盾特征时绝不锁死源站受阻，真 403 在加载稳定后才拦截', () {
      final turnstile403 = CaptchaProbeScripts.evaluateClearanceVerdict(
        domState: {
          'passed': false,
          'isShield': true,
          'running': true,
          'readyState': 'complete',
          'isError': false,
          'errorType': '',
        },
        cookieNames: {'__cf_bm'},
        initialCookieNames: const {},
        currentUrl: 'https://www.wogg.net/',
        pageTitle: '请稍候…',
        elapsedSinceLoadMs: 3200,
        currentBlockedError: '403',
      );
      expect(turnstile403.passed, isFalse);
      expect(turnstile403.blockedError, isNull);

      final genuine403 = CaptchaProbeScripts.evaluateClearanceVerdict(
        domState: {
          'passed': false,
          'isShield': false,
          'running': false,
          'readyState': 'complete',
          'isError': true,
          'errorType': '403',
        },
        cookieNames: const {},
        initialCookieNames: const {},
        currentUrl: 'https://www.example.test/',
        pageTitle: '403 Forbidden',
        elapsedSinceLoadMs: 1200,
        currentBlockedError: '403',
      );
      expect(genuine403.passed, isFalse);
      expect(genuine403.blockedError, '403');
    });
  });

  group('聚合规则目标 URL 提取与 Windows Cookie/X5 桥接兼容', () {
    test('HomeShieldBanner.resolveCaptchaTargetUrl 从 @rule 内嵌提取真实目标站点而非 git 依赖', () {
      final aggRule = HikerRule(
        id: 'agg_shell',
        title: '聚合测试壳',
        url: 'hiker://empty##fypage',
        sourceJson: '{"依赖":"https://raw.gitcode.com/demo/repo/raw/master/main.js"}',
      );
      final shieldItem = RuleItem(
        title: '人机验证',
        url: 'hiker://empty@rule=.js:((host) => setResult([]))("https://www.target-site.example")',
        colType: ArticleColType.text1,
      );
      final target = HomeShieldBanner.resolveCaptchaTargetUrl(
        shieldItem: shieldItem,
        rule: aggRule,
      );
      expect(target, 'https://www.target-site.example');
    });

    test('HybridCookieBridge.syncFromWebview 在活跃 WebView 模式下提取 HttpOnly 并合并 DOM Cookie', () async {
      final synced = await HybridCookieBridge.instance.syncFromWebview(
        Uri.parse('https://www.wogg-demo.example/'),
        ruleTitle: '测试规则',
        userAgent: AppHttpClient.resolveUserAgent('mobile'),
        hasActiveWebView: true,
        domCookieFallback: '_ga=GA1.1.100',
        cookieReaderOverride: (_) async => [
          Cookie(name: 'cf_clearance', value: 'valid_clearance_token'),
        ],
      );
      expect(synced, contains('_ga=GA1.1.100'));
      expect(synced, contains('cf_clearance=valid_clearance_token'));
      expect(
        HybridCookieBridge.instance.getMergedCookieForHost('www.wogg-demo.example', ruleTitle: '测试规则'),
        contains('cf_clearance=valid_clearance_token'),
      );
      expect(
        HybridCookieBridge.instance.getBoundUaForHost('www.wogg-demo.example'),
        AppHttpClient.defaultUa,
      );
    });

    test('EmbeddedWebviewScripts 保留 fba.parseLazyRule 并通过 getCookie 合并原生 HttpOnly Cookie', () async {
      final envScript = HikerX5BridgeScript.buildBridgeEnvironmentScript('https://www.example.test/');
      final res = await Process.run(
        'node',
        ['-e', _x5BridgeHarness],
        environment: {
          'DC_ENV_SCRIPT': envScript,
          'DC_HOOK_SCRIPT': EmbeddedWebviewScripts.bridgeAndSniffHook,
        },
      );
      expect(res.exitCode, 0, reason: '${res.stderr}');
      final data = jsonDecode((res.stdout as String).trim()) as Map<String, dynamic>;
      expect(data['hasParseLazyRule'], isTrue);
      expect(data['cookie'], contains('cf_clearance=clearance_xyz_999'));
      expect(data['cookie'], contains('_ga=GA1.1.123'));
      final calls = data['calls'] as List<dynamic>;
      expect(
        calls.any((c) => c['name'] == 'hikerBridgeParseLazyRule' && (c['args'] as List).first.toString().contains('back()')),
        isTrue,
      );
    });
  });
}
