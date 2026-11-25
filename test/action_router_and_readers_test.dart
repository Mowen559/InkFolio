import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/domain/models/reader_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('海阔视界协议与脚本解析中枢 (HikerActionParser) 测试', () {
    test('正确解析标准与无包装 lazyRule 动作', () {
      final act1 = HikerActionParser.parseScriptAction(
        'hiker://empty@lazyRule=.js:(function(p){ return 1; })({"d":"music"})',
      );
      expect(act1, isNotNull);
      expect(act1!.marker, equals('lazyRule'));
      expect(act1.baseUrl, equals('hiker://empty'));
      expect(act1.code, equals('(function(p){ return 1; })({"d":"music"})'));

      final act2 = HikerActionParser.parseScriptAction(
        'lazyRule=.js:(function(){ return "ok"; })()',
      );
      expect(act2, isNotNull);
      expect(act2!.marker, equals('lazyRule'));
      expect(act2.baseUrl, equals('hiker://empty'));
      expect(act2.code, equals('(function(){ return "ok"; })()'));

      final act3 = HikerActionParser.parseScriptAction(
        'https://vod.api/play/1001@lazyRule=.js:fetch("http://target")',
      );
      expect(act3, isNotNull);
      expect(act3!.baseUrl, equals('https://vod.api/play/1001'));
      expect(act3.code, equals('fetch("http://target")'));
    });

    test('正确解析 input://、select://、confirm:// 交互协议', () {
      final actInput = HikerActionParser.parseScriptAction(
        'input://请输入搜索词?默认值@lazyRule=.js:(function(){ return input; })()',
      );
      expect(actInput, isNotNull);
      expect(actInput!.marker, equals('input'));
      expect(actInput.baseUrl, startsWith('input://'));
      expect(actInput.code, contains('return input'));

      final actSelect = HikerActionParser.parseScriptAction(
        'select://请选择清晰度?超清,蓝光,流畅@lazyRule=.js:input',
      );
      expect(actSelect, isNotNull);
      expect(actSelect!.marker, equals('select'));
      expect(actSelect.baseUrl, startsWith('select://'));
      expect(actSelect.code, equals('input'));

      final actConfirm = HikerActionParser.parseScriptAction(
        'confirm://确认清除缓存吗？@lazyRule=.js:clearMyVar("cache")',
      );
      expect(actConfirm, isNotNull);
      expect(actConfirm!.marker, equals('confirm'));
      expect(actConfirm.baseUrl, startsWith('confirm://'));
      expect(actConfirm.code, equals('clearMyVar("cache")'));
    });

    test('正确解析二级子页面 hiker://page/ 与搜索 hiker://search 导航', () {
      final navPage = HikerActionParser.parseNavigation('hiker://page/rank_list?cate=movie');
      expect(navPage.kind, equals(HikerNavKind.page));
      expect(navPage.url, equals('hiker://page/rank_list?cate=movie'));

      final navSearch = HikerActionParser.parseNavigation('hiker://search?s=%E6%96%97%E7%BD%97&rule=Demo');
      expect(navSearch.kind, equals(HikerNavKind.search));
      expect(navSearch.keyword, equals('斗罗'));
      expect(navSearch.ruleTitle, equals('Demo'));
    });

    test('正确分类音视频流媒体直链与小说/Txt 阅读器协议', () {
      // 视频
      expect(HikerActionParser.parseNavigation('https://cdn.example.com/live/stream.m3u8').kind, equals(HikerNavKind.video));
      expect(HikerActionParser.parseNavigation('video://https://example.com/play.mp4').kind, equals(HikerNavKind.video));
      expect(HikerActionParser.parseNavigation('hiker://video?url=https%3A%2F%2Fex.com%2Fv.mp4').kind, equals(HikerNavKind.video));

      // 音频
      expect(HikerActionParser.parseNavigation('https://music.163.com/song.mp3').kind, equals(HikerNavKind.audio));
      expect(HikerActionParser.parseNavigation('hiker://audio?https://radio.cn/live.flac').kind, equals(HikerNavKind.audio));

      // 小说
      expect(HikerActionParser.parseNavigation('read://https://book.com/chapter/1').kind, equals(HikerNavKind.novel));
      expect(HikerActionParser.parseNavigation('hiker://read?https://book.com/chapter/1').kind, equals(HikerNavKind.novel));

      // Txt
      expect(HikerActionParser.parseNavigation('txt://https://novel.com/download/book.txt').kind, equals(HikerNavKind.txt));
      expect(HikerActionParser.parseNavigation('https://files.com/raw/story.txt').kind, equals(HikerNavKind.txt));

      // 漫画
      expect(HikerActionParser.parseNavigation('comic://https://manhua.com/chapter/10').kind, equals(HikerNavKind.comic));
    });

    test('正确解析 fileSelect:// 与 editFile://...@js= 虚拟文件协议且不被 splitActionPipeline 误切', () {
      const fileSelectUrl = 'fileSelect://js:var p=String(input||""); return "toast://"+p;';
      expect(HikerActionParser.splitActionPipeline(fileSelectUrl), equals([fileSelectUrl]));
      expect(HikerActionParser.parseScriptAction(fileSelectUrl), isNull);
      final fsNav = HikerActionParser.parseNavigation(fileSelectUrl);
      expect(fsNav.kind, equals(HikerNavKind.fileSelect));
      expect(fsNav.callbackJs, equals('js:var p=String(input||""); return "toast://"+p;'));

      const bareFileSelect = 'fileSelect://var p=input; toast(p);';
      expect(HikerActionParser.splitActionPipeline(bareFileSelect), equals([bareFileSelect]));
      expect(HikerActionParser.parseNavigation(bareFileSelect).kind, equals(HikerNavKind.fileSelect));

      const editWithJs = 'editFile://hiker://files/rules/demo.json@js=var x=input; toast(x);';
      expect(HikerActionParser.splitActionPipeline(editWithJs), equals([editWithJs]));
      expect(HikerActionParser.parseScriptAction(editWithJs), isNull);
      final editNav = HikerActionParser.parseNavigation(editWithJs);
      expect(editNav.kind, equals(HikerNavKind.editFile));
      expect(editNav.filePath, equals('hiker://files/rules/demo.json'));
      expect(editNav.callbackJs, equals('var x=input; toast(x);'));
    });
  });

  group('Txt 大文本智能分章算法与护眼主题测试', () {
    test('正则智能识别并拆分章节', () {
      const sampleText = '''
序言 宇宙初开
在很久很久以前，天地未分。

第一章 少年出山
大荒无垠，群山万壑间，猛兽咆哮。

第二章 绝世神兵
石村中央，一株雷击木焦黑如炭。

第三章 踏入苍茫
晨曦破晓，少年背负长剑，迈出第一步。
''';

      final chapterRegex = RegExp(
        r'(?:^|\r?\n)\s*(第[0-9一二三四五六七八九十百千万零两]+[章回节卷集部篇幕话][^\r\n]{0,35})',
        multiLine: true,
      );

      final matches = chapterRegex.allMatches(sampleText).toList();
      expect(matches.length, equals(3));
      expect(matches[0].group(1)?.trim(), equals('第一章 少年出山'));
      expect(matches[1].group(1)?.trim(), equals('第二章 绝世神兵'));
      expect(matches[2].group(1)?.trim(), equals('第三章 踏入苍茫'));
    });

    test('四大护眼主题色彩与样式完整性', () {
      for (final mode in ReaderThemeMode.values) {
        final config = ReaderThemeConfig.fromMode(mode);
        expect(config.name.isNotEmpty, isTrue);
        expect(config.background, isNotNull);
        expect(config.textColor, isNotNull);
        expect(config.barColor, isNotNull);
      }
    });
  });
}
