import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:deepcloud_mobile/core/dsl/dsl_episode_play_resolver.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_hiker_interop_helper.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_role_dispatcher.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/core/market/clipboard_import_cooldown.dart';
import 'package:deepcloud_mobile/core/market/clipboard_media_link_detector.dart';
import 'package:deepcloud_mobile/core/market/market_rule_item.dart';
import 'package:deepcloud_mobile/core/market/rule_clipboard_detector.dart';
import 'package:deepcloud_mobile/core/player/magnet/drivers/http_daemon_driver.dart';
import 'package:deepcloud_mobile/core/player/magnet/drivers/http_daemon_protocol_adapter.dart';
import 'package:deepcloud_mobile/core/player/magnet/magnet_local_daemon_launcher.dart';
import 'package:deepcloud_mobile/core/player/magnet/magnet_manager.dart';
import 'package:deepcloud_mobile/core/player/magnet/magnet_uri_normalizer.dart';
import 'package:deepcloud_mobile/core/player/player_stall_watchdog.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_app_capability_binding_store.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_capability_install_helper.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_extended_toolkit_router.dart';
import 'package:deepcloud_mobile/core/toolkits/local_credential_vault_service.dart';
import 'package:deepcloud_mobile/core/toolkits/magnet_toolkit_router.dart';
import 'package:deepcloud_mobile/core/toolkits/netdisk_account_store.dart';
import 'package:deepcloud_mobile/core/toolkits/netdisk_share_resolver.dart';
import 'package:deepcloud_mobile/core/workbench/code_environment_config.dart';

class _FakeDaemonProcess implements Process {
  final Completer<int> _exitCompleter = Completer<int>();
  bool killed = false;

  @override
  Future<int> get exitCode => _exitCompleter.future;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed = true;
    if (!_exitCompleter.isCompleted) _exitCompleter.complete(0);
    return true;
  }

  @override
  int get pid => 99999;

  @override
  IOSink get stdin => throw UnimplementedError();

  @override
  Stream<List<int>> get stdout => const Stream<List<int>>.empty();

  @override
  Stream<List<int>> get stderr => const Stream<List<int>>.empty();
}

void main() {
  tearDown(() async {
    MagnetLocalDaemonLauncher.instance.debugProcessStarter = null;
    await MagnetLocalDaemonLauncher.instance.stopManagedDaemon();
    DslEpisodePlayResolver.debugBareNetdiskResolverOverride = null;
    NetdiskAccountStore.debugCredentialOverride = null;
    LocalCredentialVaultService.resetForTest();
    DslEpisodePlayResolver.consumeLastError();
  });

  group('MagnetLocalDaemonLauncher', () {
    test('detects rqbit and torrest binary kinds and builds expected args', () {
      expect(MagnetLocalDaemonLauncher.detectBinaryKind(r'C:\tools\rqbit.exe'), MagnetBinaryKind.rqbit);
      expect(MagnetLocalDaemonLauncher.detectBinaryKind(r'/tmp/torrest'), MagnetBinaryKind.torrest);

      final rqArgs = MagnetLocalDaemonLauncher.buildLaunchArguments(
        kind: MagnetBinaryKind.rqbit,
        host: '127.0.0.1',
        port: 3030,
        downloadDir: r'D:\cache\magnet',
      );
      expect(rqArgs, ['server', 'start', r'D:\cache\magnet', '--http-api-listen-addr', '127.0.0.1:3030']);

      final trArgs = MagnetLocalDaemonLauncher.buildLaunchArguments(
        kind: MagnetBinaryKind.torrest,
        host: '127.0.0.1',
        port: 8080,
        downloadDir: r'D:\cache\magnet',
        torrestSettingsPath: r'D:\data\settings.json',
      );
      expect(trArgs, ['-port', '8080', '-settings', r'D:\data\settings.json']);
    });

    test('spawns torrest binary with settings.json when loopback daemon is offline', () async {
      final tmp = await Directory.systemTemp.createTemp('dc_magnet_launch_');
      try {
        final exeFile = File(p.join(tmp.path, 'torrest.exe'));
        await exeFile.writeAsString('stub');
        final supportDir = Directory(p.join(tmp.path, 'data'));
        final cacheDir = Directory(p.join(tmp.path, 'data', 'cache'));

        String? launchedExe;
        List<String>? launchedArgs;
        var probeCount = 0;
        final fakeProc = _FakeDaemonProcess();

        MagnetLocalDaemonLauncher.instance.debugProcessStarter = (exe, args, {workingDirectory}) async {
          launchedExe = exe;
          launchedArgs = args;
          return fakeProc;
        };

        final ok = await MagnetLocalDaemonLauncher.instance.ensureRunning(
          config: CodeEnvironmentConfig(magnetPath: exeFile.path, magnetEndpoint: 'http://127.0.0.1:3039'),
          platformOverride: 'windows',
          supportDirOverride: supportDir,
          cacheDirOverride: cacheDir,
          pollInterval: const Duration(milliseconds: 10),
          pollTimeout: const Duration(milliseconds: 300),
          healthProbe: (_) async {
            probeCount++;
            return probeCount >= 2;
          },
        );

        expect(ok, isTrue);
        expect(launchedExe, exeFile.path);
        expect(launchedArgs, containsAllInOrder(['-port', '3039', '-settings']));
        final settingsFile = File(p.join(supportDir.path, 'deepcloud_hiker_files', 'runtimes', 'magnet', 'settings.json'));
        expect(await settingsFile.exists(), isTrue);
        final settingsJson = jsonDecode(await settingsFile.readAsString()) as Map<String, dynamic>;
        expect(settingsJson['download_path'], p.join(cacheDir.path, 'magnet_downloads'));
        expect(settingsJson['torrents_path'], p.join(cacheDir.path, 'magnet_downloads', 'torrents'));
        expect(settingsJson['buffer_size'], 6291456);
        expect(settingsJson['active_dht_limit'], 200);
        expect(await Directory(settingsJson['torrents_path'] as String).exists(), isTrue);
      } finally {
        await MagnetLocalDaemonLauncher.instance.stopManagedDaemon();
        await tmp.delete(recursive: true);
      }
    });
  });

  group('HttpDaemonEngineDriver real REST flavor adaptation', () {
    test('detects and operates rqbit REST server without /health', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      final requests = <String>[];
      server.listen((req) async {
        requests.add('${req.method} ${req.uri.path}');
        if (req.method == 'GET' && req.uri.path == '/') {
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({'apis': {'/torrents': 'list'}}));
        } else if (req.method == 'GET' && req.uri.path == '/torrents') {
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({'torrents': []}));
        } else if (req.method == 'POST' && req.uri.path == '/torrents') {
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({
            'id': 7,
            'details': {
              'name': 'SampleShow',
              'files': [
                {'name': ['readme.txt'], 'length': 128},
                {'name': ['Season1', 'ep01.mkv'], 'length': 4096000},
              ],
            },
          }));
        } else if (req.method == 'POST' && req.uri.path == '/torrents/7/update_only_files') {
          req.response.write('{}');
        } else if (req.method == 'GET' && req.uri.path == '/torrents/7/stats/v1') {
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({
            'finished': false,
            'progress_bytes': 2048,
            'total_bytes': 4096,
            'live': {'download_speed': {'mbps': 8.0}},
          }));
        } else if (req.method == 'POST' && req.uri.path == '/torrents/7/forget') {
          req.response.write('{}');
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });

      final baseUrl = 'http://127.0.0.1:${server.port}';
      final driver = HttpDaemonEngineDriver(baseUrl: baseUrl);
      addTearDown(() => driver.dispose());

      expect(await driver.isAvailable(), isTrue);
      expect(await driver.init(), isTrue);

      final meta = await driver.parseMagnet('magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567');
      expect(meta, isNotNull);
      expect(meta!.torrentPath, '7');
      expect(meta.multiFile, isTrue);
      expect(meta.files.length, 2);
      expect(meta.files[1].fileName, 'ep01.mkv');
      expect(meta.files[1].subPath, 'Season1/ep01.mkv');

      final stream = await driver.startStreaming(meta.torrentPath, 1);
      expect(stream?.streamUrl, '$baseUrl/torrents/7/stream/1');

      final stats = await driver.getTaskInfo('7');
      expect(stats.downloadSize, 2048);
      expect(stats.downloadSpeed, 1000000);

      expect(await driver.stopTask('7'), isTrue);
      expect(requests, contains('POST /torrents/7/forget'));
    });

    test('detects and operates torrest REST server', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((req) async {
        if (req.method == 'GET' && req.uri.path == '/torrents') {
          req.response.headers.contentType = ContentType.json;
          req.response.write('[]');
        } else if (req.method == 'GET' && req.uri.path == '/add/magnet') {
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({'info_hash': 'deadbeef1234'}));
        } else if (req.method == 'GET' && req.uri.path == '/torrents/deadbeef1234/files') {
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode([
            {'id': 0, 'name': 'movie.mp4', 'path': 'movie.mp4', 'length': 99999},
          ]));
        } else if (req.method == 'GET' && req.uri.path == '/torrents/deadbeef1234/remove') {
          req.response.write('{}');
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });

      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final baseUrl = 'http://127.0.0.1:${server.port}';
      final flavor = await HttpDaemonProtocolAdapter.detectFlavor(client, baseUrl);
      expect(flavor, MagnetDaemonFlavor.torrest);

      final driver = HttpDaemonEngineDriver(baseUrl: baseUrl);
      addTearDown(() => driver.dispose());
      expect(await driver.init(), isTrue);

      final meta = await driver.parseMagnet('magnet:?xt=urn:btih:deadbeef1234');
      expect(meta?.torrentPath, 'deadbeef1234');
      expect(meta?.files.first.fileName, 'movie.mp4');

      final stream = await driver.startStreaming('deadbeef1234', 0);
      expect(stream?.streamUrl, '$baseUrl/torrents/deadbeef1234/files/0/serve');
      expect(await driver.stopTask('deadbeef1234'), isTrue);
    });
  });

  group('Bare Netdisk Auto-Resolution & Capability Status', () {
    test('detects and resolves bare netdisk share URLs without rule pageParams', () async {
      expect(DslEpisodePlayResolver.needsDslResolution('https://pan.quark.cn/s/abc123', pageParams: null), isTrue);
      expect(DslEpisodePlayResolver.needsDslResolution('https://example.com/movie.mp4', pageParams: null), isFalse);

      DslEpisodePlayResolver.debugBareNetdiskResolverOverride = (url) async => {
            'url': 'https://cdn.example/video.mp4@Referer=https://pan.quark.cn/',
          };
      final entries = await DslEpisodePlayResolver.resolveEntries(
        const HikerPlaybackEntry(label: '夸克', url: 'https://pan.quark.cn/s/abc123'),
        pageParams: null,
      );
      expect(entries.length, 1);
      expect(entries.first.url, 'https://cdn.example/video.mp4');
      expect(entries.first.headers['Referer'], 'https://pan.quark.cn/');

      DslEpisodePlayResolver.debugBareNetdiskResolverOverride = (url) async => {
            'url': '',
            'needLogin': true,
            'error': '请先登录夸克网盘',
          };
      final failed = await DslEpisodePlayResolver.resolveEntries(
        const HikerPlaybackEntry(label: '夸克', url: 'https://pan.quark.cn/s/abc123'),
        pageParams: null,
      );
      expect(failed, isEmpty);
      expect(DslEpisodePlayResolver.consumeLastError(), '请先登录夸克网盘');
    });

    test('computeCapabilityStatus reports hasMagnet boolean', () async {
      final status = await DslAppCapabilityBindingStore.computeCapabilityStatus('biecuile-shell-template');
      expect(status.containsKey('hasMagnet'), isTrue);
      expect(status['hasMagnet'], isA<bool>());
    });
  });

  group('ClipboardMediaLinkDetector', () {
    test('detects magnet, thunder, ed2k, and netdisk share links with passcodes', () {
      final mag = ClipboardMediaLinkDetector.detect('magnet:?xt=urn:btih:ABCDEF1234567890ABCDEF1234567890ABCDEF12&dn=Movie');
      expect(mag?.kind, ClipboardMediaLinkKind.magnet);

      final thunder = ClipboardMediaLinkDetector.detect('thunder://QUFodHRwOi8vZXhhbXBsZS5jb20vYS5tcDRaWg==');
      expect(thunder?.kind, ClipboardMediaLinkKind.magnet);

      final qk = ClipboardMediaLinkDetector.detect('分享电影给你：https://pan.quark.cn/s/abcdef123456 提取码: 8a9b');
      expect(qk?.kind, ClipboardMediaLinkKind.netdisk);
      expect(qk?.providerId, 'quark');
      expect(qk?.url, 'https://pan.quark.cn/s/abcdef123456');
      expect(qk?.passcode, '8a9b');

      final ali = ClipboardMediaLinkDetector.detect('https://www.alipan.com/s/xyz789?pwd=xy12');
      expect(ali?.kind, ClipboardMediaLinkKind.netdisk);
      expect(ali?.providerId, 'alipan');
      expect(ali?.passcode, 'xy12');
    });

    test('ignores bare netdisk homepages, dev logs, and rule JSONs', () {
      expect(ClipboardMediaLinkDetector.detect('https://pan.quark.cn/'), isNull);
      expect(ClipboardMediaLinkDetector.detect('[LocalGateway] https://pan.quark.cn/s/abc'), isNull);
      expect(ClipboardMediaLinkDetector.detect('{"kind":"DeepApp","app":{"id":"x"},"url":"https://pan.quark.cn/s/abc"}'), isNull);
    });

    test('extracts netdisk share links with fullwidth CJK punctuation, #passcode, and >600 char copy', () {
      final fullwidth = ClipboardMediaLinkDetector.detect('我用夸克网盘分享：https://pan.quark.cn/s/abc12345，提取码：9a8b');
      expect(fullwidth?.providerId, 'quark');
      expect(fullwidth?.url, 'https://pan.quark.cn/s/abc12345');
      expect(fullwidth?.passcode, '9a8b');

      final p115 = ClipboardMediaLinkDetector.detect('https://115.com/s/sw3test#x9y8');
      expect(p115?.providerId, 'pan115');
      expect(p115?.passcode, 'x9y8');

      final longText = '${'简介：' * 250}https://pan.xunlei.com/s/test999 提取码: 4321';
      expect(longText.length, greaterThan(600));
      final thunderLong = ClipboardMediaLinkDetector.detect(longText);
      expect(thunderLong?.providerId, 'thunder');
      expect(thunderLong?.url, 'https://pan.xunlei.com/s/test999');
      expect(thunderLong?.passcode, '4321');

      const realQuarkCopy = '我用夸克网盘给你分享了「181-4k.mp4」，点击链接或复制整段内容，打开「夸克APP」即可获取。\n'
          '/~4beb3cswhx~:/\n'
          '链接：https://pan.quark.cn/s/2da98587ebf8';
      final realQuark = ClipboardMediaLinkDetector.detect(realQuarkCopy);
      expect(realQuark?.kind, ClipboardMediaLinkKind.netdisk);
      expect(realQuark?.providerId, 'quark');
      expect(realQuark?.url, 'https://pan.quark.cn/s/2da98587ebf8');
    });

    test('DslRoleDispatcher.matchesProtocol normalizes provider aliases such as xunlei/aliyun/115', () {
      final pkg = DeepAppPackage.fromJson({
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'engine': 'deep-dsl-v1',
        'app': {'id': 'xunlei-lite', 'name': '迅雷简', 'version': 1, 'entryPage': 'home'},
        'roles': ['netdisk-provider', 'stream-resolver'],
        'protocols': ['xunlei', 'aliyun', '115'],
        'pages': {
          'home': {
            'title': '首页',
            'root': {'id': 'r', 'type': 'Page', 'children': []},
          }
        },
      });
      expect(DslRoleDispatcher.matchesProtocol(pkg, 'thunder'), isTrue);
      expect(DslRoleDispatcher.matchesProtocol(pkg, 'alipan'), isTrue);
      expect(DslRoleDispatcher.matchesProtocol(pkg, 'pan115'), isTrue);
      expect(DslRoleDispatcher.matchesProtocol(pkg, 'quark'), isFalse);
    });

    test('matches market items and share domains purely from self-declared roles/protocols/rules', () {
      const quarkItem = MarketRuleItem(
        id: 'video:quark-admin',
        title: 'Quark.简',
        author: 'community',
        version: '33',
        category: '影视',
        description: '夸克/UC网盘',
        icon: '',
        ruleUrl: 'https://example.invalid/q.json',
        roles: ['netdisk-provider', 'stream-resolver'],
        protocols: ['quark', 'uc'],
      );
      const xunleiItem = MarketRuleItem(
        id: 'video:xunlei-lite',
        title: '迅雷简',
        author: 'community',
        version: '1',
        category: '影视',
        description: '迅雷网盘',
        icon: '',
        ruleUrl: 'https://example.invalid/x.json',
        roles: ['netdisk-provider'],
        protocols: ['xunlei'],
      );

      final matchedUc = DslCapabilityInstallHelper.findMatchingMarketItem(
        const [quarkItem, xunleiItem],
        const CapabilityRequirement(role: 'netdisk-provider', protocol: 'uc', title: 'UC', keywords: ['uc', 'uc网盘']),
      );
      expect(matchedUc?.id, 'video:quark-admin');

      final matchedThunder = DslCapabilityInstallHelper.findMatchingMarketItem(
        const [quarkItem, xunleiItem],
        const CapabilityRequirement(role: 'netdisk-provider', protocol: 'thunder', title: '迅雷', keywords: ['thunder', 'xunlei']),
      );
      expect(matchedThunder?.id, 'video:xunlei-lite');

      final missingBaidu = DslCapabilityInstallHelper.findMatchingMarketItem(
        const [quarkItem, xunleiItem],
        const CapabilityRequirement(role: 'netdisk-provider', protocol: 'baidu', title: '百度', keywords: ['baidu', '百度']),
      );
      expect(missingBaidu, isNull);

      LocalCredentialVaultService.registerRules('netdisk', [
        {
          'key': 'custom9',
          'title': '自建网盘',
          'shareDomains': ['pan.custom9.example'],
        }
      ]);
      expect(NetdiskShareResolver.detectProvider('https://pan.custom9.example/s/xyz'), 'custom9');
    });
  });

  group('Quark Share Size-Limit Transcode & Temp-Save Fallback', () {
    test('falls back through subfolder dive, save-to-drive, and v2 transcode play when file/download hits size limit', () async {
      NetdiskAccountStore.debugCredentialOverride = (p) async => '__puus=test_cookie';
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      final deletedFids = <String>[];
      final dio = Dio();
      dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        final mapped = options.uri.replace(scheme: 'http', host: '127.0.0.1', port: server.port);
        handler.next(options.copyWith(path: mapped.toString()));
      }));

      server.listen((req) async {
        final path = req.uri.path;
        final bodyStr = await utf8.decoder.bind(req).join();
        req.response.headers.contentType = ContentType.json;
        if (path.endsWith('/share/sharepage/token')) {
          req.response.write(jsonEncode({'data': {'stoken': 'st_1', 'title': 'MovieDir'}}));
        } else if (path.endsWith('/share/sharepage/detail')) {
          final pdir = req.uri.queryParameters['pdir_fid'] ?? '0';
          if (pdir == '0') {
            req.response.write(jsonEncode({
              'data': {
                'list': [
                  {'fid': 'dir_1', 'dir': true, 'file_name': '合集目录'},
                ],
              },
            }));
          } else {
            req.response.write(jsonEncode({
              'data': {
                'list': [
                  {'fid': 'vid_1', 'dir': false, 'category': 1, 'file_name': 'EP01.mkv', 'share_fid_token': 'ft_1', 'size': 5000000000},
                ],
              },
            }));
          }
        } else if (path.endsWith('/file/download')) {
          req.response.write(jsonEncode({'status': 41102, 'message': 'download file size limit[677c6af9]'}));
        } else if (path.endsWith('/share/sharepage/save')) {
          req.response.write(jsonEncode({'data': {'task_id': 'task_9'}}));
        } else if (path.endsWith('/task')) {
          req.response.write(jsonEncode({
            'data': {
              'status': 2,
              'save_as': {
                'save_as_top_fids': ['saved_vid_1'],
              },
            },
          }));
        } else if (path.endsWith('/file/v2/play')) {
          req.response.write(jsonEncode({
            'data': {
              'video_list': [
                {'resolution': 'normal', 'video_info': {'url': 'https://cdn.example/normal.m3u8'}},
                {'resolution': 'super', 'video_info': {'url': 'https://cdn.example/super.m3u8'}},
              ],
            },
          }));
        } else if (path.endsWith('/file/delete')) {
          final b = jsonDecode(bodyStr) as Map<String, dynamic>;
          deletedFids.addAll((b['filelist'] as List).map((e) => '$e'));
          req.response.write(jsonEncode({'status': 0}));
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });

      final res = await NetdiskShareResolver.resolveSharePlay('https://pan.quark.cn/s/abc123', dio);
      expect(res['error'], isNull, reason: 'unexpected error: $res');
      expect(res['url'], startsWith('https://cdn.example/super.m3u8@'));
      expect(res['url'], contains('Cookie=__puus=test_cookie'));
      expect(res['url'], contains('Referer=https://pan.quark.cn/'));
      expect(deletedFids, ['saved_vid_1']);

      final packed = DslHikerInteropHelper.packHeadersIntoUrl(
        'https://cdn.example/a.mp4',
        DslHikerInteropHelper.coerceHeaderMap({'Referer': 'https://pan.quark.cn/'}),
      );
      expect(packed, 'https://cdn.example/a.mp4@Referer=https://pan.quark.cn/');
    });
  });

  group('Magnet Normalization, Self-Registration & Toolkit Router', () {
    test('detects magnet URIs even when dn= or tr= appears before xt=urn:', () {
      const m1 = 'magnet:?dn=BigBuckBunny&xt=urn:btih:08ada5a7a6183aae1e09d831df6748d566095a10';
      const m2 = '下载 magnet:?tr=udp%3A%2F%2Ftracker.opentrackr.org%3A1337&xt=urn:btmh:1220abcdef';
      final d1 = ClipboardMediaLinkDetector.detect(m1);
      final d2 = ClipboardMediaLinkDetector.detect(m2);
      expect(d1, isNotNull);
      expect(d1!.kind, ClipboardMediaLinkKind.magnet);
      expect(d1.url, m1);
      expect(d2, isNotNull);
      expect(d2!.kind, ClipboardMediaLinkKind.magnet);
      expect(d2.url, contains('xt=urn:btmh:1220abcdef'));
    });

    test('MagnetUriNormalizer unwraps thunder:// links and injects unique trackers', () {
      const rawMagnet = 'magnet:?xt=urn:btih:08ada5a7a6183aae1e09d831df6748d566095a10&tr=udp%3A%2F%2Fexist.example%3A6969';
      final thunderEncoded = 'thunder://${base64Encode(utf8.encode('AA${rawMagnet}ZZ'))}';
      expect(MagnetUriNormalizer.unwrapThunderUrl(thunderEncoded), rawMagnet);

      final enriched = MagnetUriNormalizer.enrichMagnetWithTrackers(
        rawMagnet,
        ['udp://exist.example:6969', 'udp://new1.example:6969', 'https://new2.example/announce'],
      );
      expect(enriched, contains('tr=udp%3A%2F%2Fnew1.example%3A6969'));
      expect(enriched, contains('tr=https%3A%2F%2Fnew2.example%2Fannounce'));
      expect('exist.example'.allMatches(enriched).length, 1);

      // Even if 30 slow http:// trackers appear first, Tier-1 udp:// trackers must still be injected first
      final mixedTrackers = [
        for (int i = 0; i < 30; i++) 'http://slow$i.example:80/announce',
        'udp://tracker.opentrackr.org:1337/announce',
        'udp://open.stealth.si:80/announce',
      ];
      final prioritized = MagnetUriNormalizer.enrichMagnetWithTrackers(
        'magnet:?xt=urn:btih:08ada5a7a6183aae1e09d831df6748d566095a10',
        mixedTrackers,
        maxAppend: 10,
      );
      expect(prioritized, contains('tracker.opentrackr.org'));
      expect(prioritized, contains('open.stealth.si'));
      expect(prioritized.indexOf('tracker.opentrackr.org'), lessThan(prioritized.indexOf('slow0.example')));
    });

    test('MagnetToolkitRouter lists multi-file torrent entries and resolves selected file stream', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        MagnetStreamingManager.instance.registerDriver(HttpDaemonEngineDriver(), setAsDefault: true);
        await server.close(force: true);
      });

      server.listen((req) async {
        final path = req.uri.path;
        req.response.headers.contentType = ContentType.json;
        if (path == '/') {
          req.response.write(jsonEncode({'apis': {'/torrents': 'list'}}));
        } else if (path == '/torrents' && req.method == 'GET') {
          req.response.write(jsonEncode({'torrents': []}));
        } else if (path == '/torrents' && req.method == 'POST') {
          req.response.write(jsonEncode({
            'id': 1,
            'details': {
              'name': 'Sintel',
              'files': [
                {'name': ['Sintel.mp4'], 'length': 129241752},
                {'name': ['poster.jpg'], 'length': 42000},
                {'name': ['Sample', 'Sintel_Trailer.mkv'], 'length': 10485760},
              ],
            },
          }));
        } else if (path == '/torrents/1/update_only_files' && req.method == 'POST') {
          req.response.write('{}');
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });

      final testDriver = HttpDaemonEngineDriver(baseUrl: 'http://127.0.0.1:${server.port}');
      MagnetStreamingManager.instance.registerDriver(testDriver, setAsDefault: true);

      final files = await MagnetToolkitRouter.query('listFiles', {
        'url': 'magnet:?xt=urn:btih:08ada5a7a6183aae1e09d831df6748d566095a10',
      }) as List<Map<String, dynamic>>;
      expect(files.length, 3);
      expect(files.first['name'], 'Sintel.mp4');
      expect(files.first['isVideo'], isTrue);
      expect(files.last['isVideo'], isFalse);

      final playRes = await DslExtendedToolkitRouter.queryExtendedToolkit(
        'magnet',
        'resolveFilePlay',
        {'torrentPath': files[1]['torrentPath'], 'fileIndex': files[1]['fileIndex']},
        Dio(),
      ) as Map<String, dynamic>;
      expect(playRes['url'], 'http://127.0.0.1:${server.port}/torrents/1/stream/2');

      final shareRes = await MagnetToolkitRouter.query('resolveShare', {
        'url': 'magnet:?xt=urn:btih:08ada5a7a6183aae1e09d831df6748d566095a10',
      }) as Map<String, dynamic>;
      expect(shareRes['title'], 'Sintel.mp4');
      expect(shareRes['url'], 'http://127.0.0.1:${server.port}/torrents/1/stream/0');
    });

    test('MagnetToolkitRouter distinguishes engine-online timeout from engine-offline unready', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        MagnetStreamingManager.instance.registerDriver(HttpDaemonEngineDriver(), setAsDefault: true);
        await server.close(force: true);
      });

      server.listen((req) async {
        req.response.headers.contentType = ContentType.json;
        if (req.uri.path == '/') {
          req.response.write(jsonEncode({'apis': {'/torrents': 'list'}}));
        } else if (req.uri.path == '/torrents' && req.method == 'GET') {
          req.response.write(jsonEncode({'torrents': []}));
        } else if (req.uri.path == '/torrents' && req.method == 'POST') {
          req.response.write(jsonEncode({'id': 2, 'details': {'name': 'Empty', 'files': []}}));
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });

      MagnetStreamingManager.instance.registerDriver(
        HttpDaemonEngineDriver(baseUrl: 'http://127.0.0.1:${server.port}'),
        setAsDefault: true,
      );

      final onlineHint = await MagnetToolkitRouter.query('listFiles', {
        'url': 'magnet:?xt=urn:btih:1111111111111111111111111111111111111111',
      }) as List<Map<String, dynamic>>;
      expect(onlineHint.single['id'], 'parse-timeout');
      expect(onlineHint.single['badge'], '超时重试');

      final extracted = await MagnetUriNormalizer.prepareForDriver(
        '链接：magnet:?xt=urn:btih:08ada5a7a6183aae1e09d831df6748d566095a10',
        driverId: 'http_daemon',
        trackersOverride: const ['udp://tracker.opentrackr.org:1337/announce'],
      );
      expect(extracted, startsWith('magnet:?xt=urn:btih:08ada5a7'));
      expect(extracted, contains('tracker.opentrackr.org'));
    });

    test('Torrest adapter reuses existing torrent on HTTP 500 duplicate-add error', () async {
      const hash = '209c8226b299b308beaf2b9cd3fb49212dbd13ec';
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var filesCalls = 0;

      server.listen((req) async {
        req.response.headers.contentType = ContentType.json;
        if (req.uri.path == '/torrents') {
          req.response.write('[]');
        } else if (req.uri.path == '/add/magnet') {
          req.response.statusCode = 500;
          req.response.write('{"error":"torrent already added"}');
        } else if (req.uri.path == '/torrents/$hash/files') {
          filesCalls++;
          if (filesCalls >= 2) {
            req.response.write(jsonEncode([
              {'id': 8, 'name': 'Tears of Steel.webm', 'path': 'Tears of Steel\\Tears of Steel.webm', 'length': 571346576},
            ]));
          } else {
            req.response.statusCode = 500;
            req.response.write('{"error":"no metadata"}');
          }
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });

      final driver = HttpDaemonEngineDriver(baseUrl: 'http://127.0.0.1:${server.port}');
      addTearDown(() => driver.dispose());
      expect(await driver.init(), isTrue);
      final meta = await driver.parseMagnet('magnet:?xt=urn:btih:$hash');
      expect(meta, isNotNull);
      expect(meta!.files.single.fileName, 'Tears of Steel.webm');
    });

    test('stopStreamForUrl stops single Torrest file download on exit without removing torrent', () async {
      const hash = '209c8226b299b308beaf2b9cd3fb49212dbd13ec';
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final hits = <String>[];
      server.listen((req) async {
        hits.add(req.uri.path);
        req.response.write('{"message":"stopped"}');
        await req.response.close();
      });
      final ok = await MagnetStreamingManager.instance.stopStreamForUrl(
        'http://127.0.0.1:${server.port}/torrents/$hash/files/8/serve',
      );
      expect(ok, isTrue);
      expect(hits, ['/torrents/$hash/files/8/stop']);
    });

    test('matches self-registered magnet-provider from rule repository catalog', () {
      const magnetItem = MarketRuleItem(
        id: 'tool:toolkit-magnet-player',
        title: '磁力云播',
        author: 'DeepCloud Community',
        version: '1',
        category: '工具',
        description: '磁力与种子解析选集服务',
        icon: '',
        ruleUrl: 'rules/tool/toolkit-magnet-player/rule.json',
        roles: ['magnet-provider', 'stream-resolver'],
        protocols: ['magnet', 'thunder', 'ed2k'],
      );
      const req = CapabilityRequirement(
        role: 'magnet-provider',
        protocol: 'magnet',
        title: '磁力解析与选集服务',
        keywords: ['magnet', '磁力'],
      );
      final matched = DslCapabilityInstallHelper.findMatchingMarketItem([magnetItem], req);
      expect(matched, isNotNull);
      expect(matched!.id, 'tool:toolkit-magnet-player');
    });

    test('RuleClipboardDetector still detects magnet/netdisk even if previously recorded in cooldown', () async {
      const mag = 'magnet:?xt=urn:btih:08ada5a7a6183aae1e09d831df6748d566095a10';
      await ClipboardImportCooldown.recordImported(mag);
      RuleClipboardDetector.instance.resetHistory();
      final res = await RuleClipboardDetector.instance.detectText(mag);
      expect(res, isNotNull);
      expect(res!.mediaLink?.kind, ClipboardMediaLinkKind.magnet);
      expect(res.mediaLink?.url, mag);
    });

    test('PlayerStallWatchdog detects local torrent streams and extends startup timeout for P2P', () {
      expect(PlayerStallWatchdog.isLocalTorrentStreamUrl('http://127.0.0.1:3030/torrents/abc/files/5/serve'), isTrue);
      expect(PlayerStallWatchdog.isLocalTorrentStreamUrl('http://127.0.0.1:3030/torrents/1/stream/0'), isTrue);
      expect(PlayerStallWatchdog.isLocalTorrentStreamUrl('https://cdn.example/video.mp4'), isFalse);

      final watchdog = PlayerStallWatchdog();
      final t0 = DateTime(2026, 12, 10, 1, 0, 0);
      watchdog.resetForNewEpisode(t0);
      watchdog.setStreamMode(isP2pStream: true);

      // Initialize first check
      watchdog.evaluate(
        isBuffering: true,
        isPlaying: false,
        isInitialized: true,
        hasRenderedFirstFrame: false,
        isResolving: false,
        isRecovering: false,
        isSeeking: false,
        position: Duration.zero,
        now: t0,
      );

      // At 25s (past normal 18s CDN timeout), P2P mode must NOT prematurely kill playback
      final at25s = watchdog.evaluate(
        isBuffering: true,
        isPlaying: false,
        isInitialized: true,
        hasRenderedFirstFrame: false,
        isResolving: false,
        isRecovering: false,
        isSeeking: false,
        position: Duration.zero,
        now: t0.add(const Duration(seconds: 25)),
      );
      expect(at25s, StallRecoveryAction.none);

      // At 95s (past 90s P2P startup threshold), watchdog may finally escalate
      final at95s = watchdog.evaluate(
        isBuffering: true,
        isPlaying: false,
        isInitialized: true,
        hasRenderedFirstFrame: false,
        isResolving: false,
        isRecovering: false,
        isSeeking: false,
        position: Duration.zero,
        now: t0.add(const Duration(seconds: 95)),
      );
      expect(at95s, StallRecoveryAction.hardStallFailover);
    });
  });
}
