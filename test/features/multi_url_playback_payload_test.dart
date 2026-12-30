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

    test('5. x5Play:// 前缀 + JS 字面量键名解析出 URL 与独立 headers', () {
      const x5Payload =
          'x5Play://{urls:["http://111.170.58.66:2628/hls/abc.m3u8?token=t1"],names:["默认"],headers:[{"User-Agent":"Mozilla/5.0 Hiker","Referer":"https://example.com/play"}]}';

      // 不得误判为 JS 闭包触发 eval
      expect(HikerActionParser.parseScriptAction(x5Payload), isNull);
      expect(HikerActionParser.parseScriptAction('#noLoading#$x5Payload'), isNull);

      expect(HikerActionDispatcher.isMediaUrl(x5Payload), isTrue);
      expect(HikerActionParser.parseNavigation(x5Payload).kind,
          equals(HikerNavKind.video));

      final entries = HikerActionParser.parsePlaybackPayload(x5Payload);
      expect(entries.length, equals(1));
      expect(entries.first.label, equals('默认'));
      expect(entries.first.url,
          equals('http://111.170.58.66:2628/hls/abc.m3u8?token=t1'));
      expect(entries.first.headers['User-Agent'], equals('Mozilla/5.0 Hiker'));
      expect(entries.first.headers['Referer'], equals('https://example.com/play'));

      // 多线路 + 每线路独立 headers + #isVideo=true# 后缀
      const multi =
          'x5Play://{urls:["https://a.example.com/1.m3u8","https://b.example.com/2.m3u8"],names:["线路1","线路2"],headers:[{"User-Agent":"UA1"},{"User-Agent":"UA2","Referer":"https://ref.example.com/"}]}#isVideo=true#';
      expect(HikerActionParser.parseScriptAction(multi), isNull);
      final multiEntries = HikerActionParser.parsePlaybackPayload(multi);
      expect(multiEntries.length, equals(2));
      expect(multiEntries[0].label, equals('线路1'));
      expect(multiEntries[0].headers['User-Agent'], equals('UA1'));
      expect(multiEntries[1].label, equals('线路2'));
      expect(multiEntries[1].url, equals('https://b.example.com/2.m3u8'));
      expect(multiEntries[1].headers['User-Agent'], equals('UA2'));
      expect(multiEntries[1].headers['Referer'], equals('https://ref.example.com/'));
    });

    test('6. 通用 <scheme>:// 前缀 + 单引号 JS 对象字面量（含转义引号与花括号）正确解析', () {
      const customPayload =
          "customPlay://{urls:['https://cdn.example.com/v.m3u8?a=1&b=2'],names:['it\\'s \"HD\"}'],headers:[{'User-Agent':'UA-Single','Referer':'https://ref.example.com/'}]}#isVideo=true#";

      expect(HikerActionParser.parseScriptAction(customPayload), isNull);
      expect(HikerActionParser.parseNavigation(customPayload).kind,
          equals(HikerNavKind.video));

      final entries = HikerActionParser.parsePlaybackPayload(customPayload);
      expect(entries.length, equals(1));
      expect(entries.single.label, equals('it\'s "HD"}'));
      expect(entries.single.url, equals('https://cdn.example.com/v.m3u8?a=1&b=2'));
      expect(entries.single.headers['User-Agent'], equals('UA-Single'));
      expect(entries.single.headers['Referer'], equals('https://ref.example.com/'));

      // 未闭合单引号应安全返回 null，不抛异常
      expect(HikerActionParser.parsePlaybackPayload("customPlay://{urls:['https://broken}"), isEmpty);
    });

    test('7. headers 短于 urls 时越界线路不再复用最后一条 header；#isM3u8# 被剥离并按 HLS 处理', () {
      final payload = jsonEncode({
        'urls': [
          'https://cdn.example.com/1.m3u8',
          'https://cdn.example.com/2.m3u8',
          'https://cdn.example.com/3.m3u8',
        ],
        'headers': [
          {'Referer': 'https://a.example.com/'},
          {'Referer': 'https://b.example.com/'},
        ],
      });
      final entries = HikerActionParser.parsePlaybackPayload(payload);
      expect(entries.length, 3);
      expect(entries[0].headers['Referer'], 'https://a.example.com/');
      expect(entries[1].headers['Referer'], 'https://b.example.com/');
      expect(entries[2].headers['Referer'], isNull);

      final stripped = HikerActionParser.extractUrlAndHeaders(
          'https://cdn.example.com/x.m3u8;{Referer@https://r.example.com/}#isM3u8#');
      expect(stripped.url, 'https://cdn.example.com/x.m3u8');
      expect(stripped.headers['Referer'], 'https://r.example.com/');

      // 无扩展名的 HLS 地址靠 #isM3u8# 标记仍按视频 + HLS 管线识别
      final nav = HikerActionParser.parseNavigation(
          'https://cdn.example.com/live?token=1#isM3u8#');
      expect(nav.kind, HikerNavKind.video);
    });
  });
}
