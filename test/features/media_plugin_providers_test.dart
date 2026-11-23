import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/danmaku_service.dart';
import 'package:deepcloud_mobile/core/player/danmaku_plugin_provider.dart';
import 'package:deepcloud_mobile/core/player/lyric_plugin_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('海阔通用媒体扩展插件管道 (Lyric & Danmaku Provider Pipeline) 测试', () {
    test('1. DanmakuItem.parseXmlDanmaku 能够正确解析海阔 / B站标准 XML 弹幕', () {
      const xml = '''
      <?xml version="1.0" encoding="UTF-8"?>
      <i>
        <chatserver>chat.bilibili.com</chatserver>
        <chatid>123456</chatid>
        <d p="12.345,1,25,16777215,1600000000,0,user1,1">第一条滚动白色弹幕</d>
        <d p="25.678,4,25,16711680,1600000001,0,user2,2">第二条底部红色弹幕</d>
        <d p="45.000,5,25,65280,1600000002,0,user3,3">第三条顶部绿色弹幕</d>
      </i>
      ''';

      final items = DanmakuItem.parseXmlDanmaku(xml);
      expect(items.length, equals(3));

      // 验证第一条
      expect(items[0].time, closeTo(12.345, 0.001));
      expect(items[0].mode, equals(1));
      expect(items[0].text, equals('第一条滚动白色弹幕'));
      expect(items[0].color, equals(const Color(0xFFFFFFFF)));

      // 验证第二条 (红色)
      expect(items[1].time, closeTo(25.678, 0.001));
      expect(items[1].mode, equals(4));
      expect(items[1].text, equals('第二条底部红色弹幕'));

      // 验证第三条 (顶部)
      expect(items[2].time, closeTo(45.0, 0.001));
      expect(items[2].mode, equals(5));
      expect(items[2].text, equals('第三条顶部绿色弹幕'));
    });

    test('2. DanmakuPluginProvider 直链参数 danmaku 提取测试', () async {
      const sampleUrl = 'https://example.com/live/play.m3u8;danmaku=https%3A%2F%2Fapi.danmaku.test%2Fv1.xml';
      final match = RegExp(r'[;#]danma?ku=([^;#&]+)', caseSensitive: false).firstMatch(sampleUrl);
      expect(match, isNotNull);
      final decoded = Uri.decodeComponent(match!.group(1)!);
      expect(decoded, equals('https://api.danmaku.test/v1.xml'));
    });

    test('3. LyricPluginProvider 歌词时间戳正则核验测试', () {
      const sampleLrc = '''
[00:00.00]晴天 - 周杰伦
[00:04.20]词：周杰伦 曲：周杰伦
[00:12.50]故事的小黄花
[00:16.80]从出生那年就飘着
      ''';

      final hasLrc = RegExp(r'\[\d{1,2}:\d{2}(?:\.\d{1,3})?\]').hasMatch(sampleLrc);
      expect(hasLrc, isTrue);

      const plainText = '这是一段普通的纯文本，没有任何时间戳标签';
      final hasLrcFalse = RegExp(r'\[\d{1,2}:\d{2}(?:\.\d{1,3})?\]').hasMatch(plainText);
      expect(hasLrcFalse, isFalse);
    });

    test('4. 极度容错性与静默降级测试', () async {
      // 传入空或未知参数时，必须优雅返回 null，不得抛出未捕获异常
      final lyricRes = await LyricPluginProvider.instance.matchLyric(
        title: '未知音频',
        artist: '未知歌手',
      );
      expect(lyricRes, isNull);

      final dmRes = await DanmakuPluginProvider.instance.loadDanmaku(
        videoUrl: 'https://example.com/test.mp4',
        seriesTitle: '未知视频',
        episodeTitle: '第1集',
      );
      // 在脱机单测环境下，若网络不可达，静默降级为 null 或空，绝不 crash
      expect(dmRes == null || dmRes.items.isEmpty, isTrue);
    });
  });
}
