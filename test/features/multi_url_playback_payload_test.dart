import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/router/action_media_parser.dart';
import 'package:deepcloud_mobile/core/router/hiker_action.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';

void main() {
  group('海阔多线路/多画质 JSON 播放载荷解析与防误判 eval 回归测试', () {
    const t9Payload = '''
{"urls":["https://ppvod011.blbtgg.com/splitOut/20261016/1412999/V20261016134546776551412999/index.m3u8?auth_key=1","https://ppvod011.blbtgg.com/splitOut/20261016/1412998/V20261016134546465091412998/index.m3u8?auth_key=2","https://ppvod011.blbtgg.com/splitOut/20261016/1412991/V20261016133333538011412991/index.m3u8?auth_key=3"],"names":["蓝光(需登录)","高清(需登录)","标清"],"headers":[{"User-Agent":"Mozilla/5.0 Chrome/126.0.0.0"},{"User-Agent":"Mozilla/5.0 Chrome/126.0.0.0"},{"User-Agent":"Mozilla/5.0 Chrome/126.0.0.0"}]}''';

    test('1. JSON 播放载荷绝不被误判为 JS 闭包触发 QuickJS expecting ; 报错', () {
      final cleanPayload = t9Payload.trim();
      final script = HikerActionParser.parseScriptAction(cleanPayload);
      expect(script, isNull);

      // 真正的 JS 闭包与代码块仍需正常识别为脚本动作
      final closure = HikerActionParser.parseScriptAction('(() => { return "ok"; })()');
      expect(closure, isNotNull);
      expect(closure!.marker, equals('eval'));

      final jsBlock = HikerActionParser.parseScriptAction('{ var a = 1; return a; }');
      expect(jsBlock, isNotNull);
      expect(jsBlock!.marker, equals('eval'));
    });

    test('2. 精准解包 T9影院 多清晰度 urls/names/headers 并识别为视频直链导航', () {
      final cleanPayload = t9Payload.trim();
      expect(HikerActionDispatcher.isMediaUrl(cleanPayload), isTrue);

      final nav = HikerActionParser.parseNavigation(cleanPayload);
      expect(nav.kind, equals(HikerNavKind.video));

      final entries = HikerActionParser.parsePlaybackPayload(cleanPayload);
      expect(entries.length, equals(3));

      expect(entries[0].label, equals('蓝光(需登录)'));
      expect(entries[0].url, contains('/1412999/'));
      expect(entries[0].headers['User-Agent'], equals('Mozilla/5.0 Chrome/126.0.0.0'));

      expect(entries[1].label, equals('高清(需登录)'));
      expect(entries[1].url, contains('/1412998/'));

      expect(entries[2].label, equals('标清'));
      expect(entries[2].url, contains('/1412991/'));
    });

    test('3. 兼容成对清晰度数组、嵌套 data 信封与内联 ;Referer 后缀', () {
      final pairedJson = jsonEncode({
        'data': {
          'urls': [
            '超清',
            'https://cdn.example.com/hd.m3u8;{Referer@https://site.example.com/}',
            '标清',
            'https://cdn.example.com/sd.m3u8',
          ],
          'headers': [
            {'User-Agent': 'CustomUA/1.0'}
          ],
        }
      });

      final entries = HikerActionParser.parsePlaybackPayload(pairedJson);
      expect(entries.length, equals(2));
      expect(entries[0].label, equals('超清'));
      expect(entries[0].url, equals('https://cdn.example.com/hd.m3u8'));
      expect(entries[0].headers['Referer'], equals('https://site.example.com/'));
      expect(entries[0].headers['User-Agent'], equals('CustomUA/1.0'));

      expect(entries[1].label, equals('标清'));
      expect(entries[1].url, equals('https://cdn.example.com/sd.m3u8'));
    });

    test('4. 带 #isMusic=true# 等海阔修饰符后缀的 JSON 音频载荷绝不误判为 JS eval', () {
      const musicPayload =
          '{"urls":["https://stream.example.com/track?vkey=abc#frag"],"lyric":"hiker://files/cache/wdlrc_1.lrc"}#isMusic=true#';

      // 不应识别为 JS 脚本（避免传入 QuickJS eval 抛出 expecting ";"）
      expect(HikerActionParser.parseScriptAction(musicPayload), isNull);

      // 外层 #isMusic=true# 即使链接无扩展名、preferAudio=false 也必须识别为音频
      final nav = HikerActionParser.parseNavigation(musicPayload, preferAudio: false);
      expect(nav.kind, equals(HikerNavKind.audio));

      // ActionMediaParser 与 PlaybackPayloadParser 均可无损解包 URL 与 lyric（同一模型实例）
      final entries = HikerActionParser.parsePlaybackPayload(musicPayload);
      expect(entries.length, equals(1));
      expect(entries.first.url, equals('https://stream.example.com/track?vkey=abc#frag'));
      expect(entries.first.lyric, equals('hiker://files/cache/wdlrc_1.lrc'));
      final mediaEntries = ActionMediaParser.parsePlaybackPayload(musicPayload);
      expect(mediaEntries.single.url, equals(entries.single.url));
      expect(mediaEntries.single.lyric, equals(entries.single.lyric));
      expect(ActionMediaParser.parseMediaNavigation(musicPayload)?.kind, equals(HikerNavKind.audio));

      // 带前置 #noLoading# 及后置 ;{Referer} 的 JSON 视频载荷也应正确识别与合并请求头
      const videoWithModifiers =
          '#noLoading#{"urls":["https://cdn.example.com/v.m3u8"]};{Referer@https://ref.example.com/}#isVideo=true#';
      expect(HikerActionParser.parseScriptAction(videoWithModifiers), isNull);
      expect(HikerActionParser.parseNavigation(videoWithModifiers).kind, equals(HikerNavKind.video));
      final vEntries = HikerActionParser.parsePlaybackPayload(videoWithModifiers);
      expect(vEntries.single.url, equals('https://cdn.example.com/v.m3u8'));
      expect(vEntries.single.headers['Referer'], equals('https://ref.example.com/'));

      // 合法 JS 代码块后缀仍应保留为 eval，不被误当作 JSON
      final jsCode = HikerActionParser.parseScriptAction('{ "a": 1 }; alert(1)');
      expect(jsCode, isNotNull);
    });
  });
}
