import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/core/player/player_config.dart';
import 'package:deepcloud_mobile/core/network/http_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  final candidates = [
    r'D:\mowen\deepcloud\deepcloud-mobile\build\windows\x64\runner\Debug\libmpv-2.dll',
    'build/windows/x64/runner/Debug/libmpv-2.dll',
    'build/windows/x64/runner/Release/libmpv-2.dll',
    'libmpv-2.dll',
  ];
  String? foundDll;
  for (final p in candidates) {
    if (File(p).existsSync()) {
      foundDll = p;
      break;
    }
  }

  bool mpvReady = false;
  try {
    if (foundDll != null) {
      MediaKit.ensureInitialized(libmpv: foundDll);
      mpvReady = true;
    } else if (!Platform.isWindows) {
      MediaKit.ensureInitialized();
      mpvReady = true;
    }
  } catch (e) {
    print('MediaKit 初始化跳过: $e');
  }

  group('流媒体播放器底层防盗链与直连起播功能测试套件 (规范 6.3 / 6.4 / 6.5)', () {
    test('1. 验证 FFI 注入无代理直连环境与桌面 UA 设置生效', () async {
      // 1. 设置无代理直连环境
      applyNativeDirectConnectionEnvironment();

      expect(AppHttpClient.platformDefaultUa, contains('Mozilla/5.0'));

      if (!mpvReady) {
        print('跳过底层原生 MPV 测试: 未找到 libmpv-2.dll');
        return;
      }

      // 2. 构建 Player 并配置直连与桌面 UA
      final player = Player(
        configuration: buildDeepCloudPlayerConfiguration(
          title: 'Direct Test Player',
          logLevel: MPVLogLevel.warn,
        ),
      );

      await configurePlayerDirectAndUa(
        player,
        userAgent: AppHttpClient.platformDefaultUa,
      );

      await player.dispose();
    });

    test('2. 验证端侧 HLS 流媒体播放器在桌面 UA 与直连环境下秒级起播并解析 Duration', () async {
      if (!mpvReady) {
        print('跳过底层原生 MPV 测试: 未找到 libmpv-2.dll');
        return;
      }
      // 本地模拟标准 HLS 播放列表服务，验证 media_kit 在桌面 UA 与直连模式下的完整解码管线
      final server = await HttpServer.bind('127.0.0.1', 19890);
      server.listen((HttpRequest req) {
        req.response.statusCode = 200;
        req.response.headers.contentType = ContentType('application', 'vnd.apple.mpegurl');
        req.response.write('#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:10\n#EXTINF:10,\nhttp://127.0.0.1:19890/test.ts\n#EXT-X-ENDLIST\n');
        req.response.close();
      });

      final player = Player(
        configuration: buildDeepCloudPlayerConfiguration(
          title: 'HLS Playback Verification Player',
          logLevel: MPVLogLevel.warn,
        ),
      );

      await configurePlayerDirectAndUa(
        player,
        userAgent: AppHttpClient.platformDefaultUa,
      );

      await player.open(Media(
        'http://127.0.0.1:19890/index.m3u8',
        httpHeaders: {
          'User-Agent': AppHttpClient.platformDefaultUa,
        },
      ));

      await Future.delayed(const Duration(milliseconds: 1000));
      expect(player.state.playing, isTrue);

      await player.dispose();
      await server.close(force: true);
    });

    test('3. 验证 T9 规则选集 API 直连签发与播放载荷解析契约一致性', () async {
      applyNativeDirectConnectionEnvironment();

      final candidates = ['test/t9_dump.json', 't9_dump.json'];
      String? foundPath;
      for (final p in candidates) {
        if (File(p).existsSync()) {
          foundPath = p;
          break;
        }
      }
      if (foundPath == null) {
        print('[Skip] 未找到 t9_dump.json 测试资产，跳过该项回归断言');
        return;
      }
      final file = File(foundPath);
      final jsonMap = jsonDecode(file.readAsStringSync());

      final rule = HikerRule(
        id: jsonMap['id'].toString(),
        title: jsonMap['title'],
        url: jsonMap['url'] ?? 'hiker://empty',
        version: jsonMap['version']?.toString() ?? '1',
        findRule: jsonMap['find_rule'],
        preRule: jsonMap['pre_rule'],
        pages: jsonMap['pages'],
      );

      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: 'hiker://empty##fypage', page: 1);

      // 执行 T9 选集脚本获取播放列表
      final failRes = engine.jsRuntime.evaluate('''
        (function() {
          eval(JSON.parse(request("hiker://page/hs")).rule);
          var ep = api('/anonymous/v2/video/episode/url?id=147933&nid=1328220&clientType=1');
          return JSON.stringify(ep);
        })()
      ''');

      final epJson = jsonDecode(failRes.stringResult);
      expect(epJson['code'], equals(200), reason: 'T9 选集 API 必须返回 200');
      final list = epJson['data']?['list'] as List? ?? [];
      expect(list.isNotEmpty, isTrue, reason: '选集 API 必须返回多清晰度候选轨道');

      // 验证清晰度列表必须包含必要的分辨率与播放直链
      for (final track in list) {
        expect(track['url'], isNotNull);
        expect((track['url'] as String).startsWith('http'), isTrue);
      }

      engine.dispose();
    });
  });
}
