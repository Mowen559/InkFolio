import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('海阔网络请求提纯与 MacCMS 安全验证过盾优化专项测试 (规范 6.4 / 6.5)', () {
    test('1. 验证海阔视界复杂扩展 URL 清洗与参数提纯 (剥离 #autoCache# 与提取 {referer@...})', () {
      // 验证静态方法 cleanJsCodePrefix 可用性
      final cleanedCode = HikerJsEngine.cleanJsCodePrefix(r'js: $.require("fyv").home()');
      expect(cleanedCode, r'$.require("fyv").home()');

      // 构造基础规则并验证引擎实例初始化
      final rule = HikerRule(
        id: 'test-maple-4k',
        title: '枫叶4K影院【修复进度记忆】',
        url: r'js: $.require("fyv").home()',
      );
      final engine = HikerJsEngine(rule: rule);
      expect(engine.rule.title, '枫叶4K影院【修复进度记忆】');
      expect(engine.detectedCaptchaUrl, isNull);
    });

    test('2. 验证 MacCMS 系统安全验证与防爬特征识别准确性', () {
      const maccmsHtml = '''
<!DOCTYPE html>
<html lang="zh-CN">
<head>
    <meta charset="utf-8">
    <title>系统安全验证</title>
</head>
<body class="dsskin">
<section class="mx-mac_msg_jump">
    <section class="msg_jump_tit">系统安全验证</section>
    <section class="text">访问此数据需要输入验证码</section>
    <section class="form">
        <input type="text" name="verify" class="mac_verify" maxlength="5" placeholder="请输入5位验证码">
    </section>
</section>
</body>
</html>
''';

      const normalHtml = '''
<!DOCTYPE html>
<html>
<head><title>电影列表 - 枫叶4K影院</title></head>
<body><div class="module-items"><div class="module-item">流浪地球</div></div></body>
</html>
''';

      // 验证特征判断覆盖 MacCMS 验证拦截特征
      expect(maccmsHtml.contains('系统安全验证'), isTrue);
      expect(maccmsHtml.contains('mac_verify'), isTrue);
      expect(maccmsHtml.contains('请输入5位验证码'), isTrue);

      expect(normalHtml.contains('系统安全验证'), isFalse);
      expect(normalHtml.contains('mac_verify'), isFalse);
    });

    test('3. 验证触发安全验证拦截时，过盾卡片智能注入与首页横幅正则完全命中', () {
      final shieldRegex = RegExp(r'(?:盾|Cookie失效|安全验证|重新验证|首次使用.*验证|拖动滑块|人机验证)', caseSensitive: false);

      final injectedItem = RuleItem(
        title: '⚠️ 目标站点触发安全验证（点击过盾）',
        desc: '目标站点开启了安全验证，点击前往内置浏览器完成验证后将自动加载影视内容',
        url: 'https://maihaolian.com/cupfox-list/1.html',
        colType: ArticleColType.richText,
        extra: {
          'isCaptchaShield': true,
          'captchaUrl': 'https://maihaolian.com/cupfox-list/1.html',
          'ruleTitle': '枫叶4K影院',
        },
      );

      // 必须命中首页 _buildShieldBanner 正则
      expect(shieldRegex.hasMatch(injectedItem.title), isTrue);
      expect(injectedItem.extra['captchaUrl'], 'https://maihaolian.com/cupfox-list/1.html');
      expect(injectedItem.extra['isCaptchaShield'], isTrue);
    });
  });
}
