import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/bridge/engine_network_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('人机验证盾启发式嗅探防误判与纯错误页阻断测试 (WAF False Positive & Error Guard)', () {
    test('1. 验证标准 404 Not Found 页面（含 Cloudflare / Ray ID 页脚）绝对不误判为人机盾', () {
      const nginx404 = '''
        <!DOCTYPE html>
        <html>
        <head><title>404 Not Found</title></head>
        <body>
        <center><h1>404 Not Found</h1></center>
        <hr><center>nginx</center>
        </body>
        </html>
      ''';
      expect(EngineNetworkBridge.isCaptchaOrWafResponse(nginx404), isFalse);

      const cloudflare404 = '''
        <!DOCTYPE html>
        <html>
        <head><title>Page not found · Cloudflare</title></head>
        <body>
        <center><h1>404 - Not Found</h1></center>
        <p>The requested URL was not found on this server.</p>
        <div>Ray ID: 7b1234567890abcdef &bull; Your IP: 1.2.3.4</div>
        <center>cloudflare</center>
        </body>
        </html>
      ''';
      expect(EngineNetworkBridge.isCaptchaOrWafResponse(cloudflare404), isFalse);
    });

    test('2. 验证标准 403 Forbidden nginx 页面（如 block.html）绝对不误判为人机盾', () {
      const nginx403 = '''
        <!DOCTYPE html>
        <html>
        <head><meta charset="utf-8"><title>403 Forbidden</title></head>
        <body>
        <center><h1>403 Forbidden</h1></center>
        <hr><center>nginx</center>
        </body>
        </html>
      ''';
      expect(EngineNetworkBridge.isCaptchaOrWafResponse(nginx403), isFalse);

      const apache403 = '''
        <!DOCTYPE HTML PUBLIC "-//IETF//DTD HTML 2.0//EN">
        <html><head>
        <title>403 Forbidden</title>
        </head><body>
        <h1>403 Forbidden</h1>
        <p>You don't have permission to access this resource.</p>
        <hr>
        <address>Apache/2.4.52 Server at example.com Port 443</address>
        </body></html>
      ''';
      expect(EngineNetworkBridge.isCaptchaOrWafResponse(apache403), isFalse);
    });

    test('3. 验证 502 / 521 / 522 宕机错误页（带 Cloudflare / Ray ID）绝对不误判为人机盾', () {
      const cf502 = '''
        <!DOCTYPE html>
        <html>
        <head><title>502 Bad Gateway</title></head>
        <body>
        <center><h1>502 Bad Gateway</h1></center>
        <p>Host server is down.</p>
        <center>cloudflare</center>
        <div>Ray ID: 8872bcaef1234567</div>
        </body>
        </html>
      ''';
      expect(EngineNetworkBridge.isCaptchaOrWafResponse(cf502), isFalse);

      const cf521 = '''
        <!DOCTYPE html>
        <html>
        <head><title>521 Web server is down</title></head>
        <body>
        <h1>Error 521 - Web server is down</h1>
        <div>Ray ID: 99a123bc45de • Cloudflare</div>
        </body>
        </html>
      ''';
      expect(EngineNetworkBridge.isCaptchaOrWafResponse(cf521), isFalse);
    });

    test('4. 验证真实 Cloudflare Turnstile / 5秒盾特征 100% 精准识别', () {
      const turnstileHtml = '''
        <html>
        <head><title>Just a moment...</title></head>
        <body>
        <div id="cf-challenge-running">Checking your browser before accessing site.</div>
        <div class="cf-turnstile" data-sitekey="0x4AAAAAA"></div>
        <script src="https://challenges.cloudflare.com/turnstile/v0/api.js"></script>
        </body>
        </html>
      ''';
      expect(EngineNetworkBridge.isCaptchaOrWafResponse(turnstileHtml), isTrue);

      const platformHtml = '''
        <html>
        <body>
        <div id="challenge-running">Please verify you are human</div>
        <script src="/cdn-cgi/challenge-platform/scripts/turnstile.js"></script>
        </body>
        </html>
      ''';
      expect(EngineNetworkBridge.isCaptchaOrWafResponse(platformHtml), isTrue);
    });

    test('5. 验证国内主流滑块、人机验证与系统验证码 100% 精准识别', () {
      const sliderHtml = '''
        <html>
        <body>
        <div class="box">请完成滑动验证后继续访问</div>
        <div id="slide-captcha">拖动滑块</div>
        </body>
        </html>
      ''';
      expect(EngineNetworkBridge.isCaptchaOrWafResponse(sliderHtml), isTrue);

      const maccmsVerifyHtml = '''
        <html>
        <head><title>系统安全验证</title></head>
        <body>
        <p>访问此数据需要输入验证码</p>
        <img src="/captcha.php?type=code" />
        <input name="mac_verify" />
        </body>
        </html>
      ''';
      expect(EngineNetworkBridge.isCaptchaOrWafResponse(maccmsVerifyHtml), isTrue);
    });
  });
}
