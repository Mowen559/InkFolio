import 'dart:io';
import 'dart:typed_data';
import 'package:deepcloud_mobile/core/agent/native_agent_bridge.dart';
import 'package:deepcloud_mobile/core/market/rule_key_vault_service.dart';
import 'package:deepcloud_mobile/core/player/local_media_proxy_relay_cache.dart';
import 'package:deepcloud_mobile/core/player/local_media_proxy_service.dart';
import 'package:deepcloud_mobile/core/player/player_config.dart';
import 'package:deepcloud_mobile/core/player/racing_quality_policy.dart';
import 'package:deepcloud_mobile/core/player/video_fast_loader_service.dart';
import 'package:deepcloud_mobile/core/player/warm_player_slot.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

class _CmdRecordingPlatform extends PlatformPlayer {
  _CmdRecordingPlatform() : super(configuration: const PlayerConfiguration());
  final List<List<String>> commands = [];
  final List<(String, String)> properties = [];

  Future<void> setProperty(String k, String v) async => properties.add((k, v));
  Future<void> command(List<String> args) async => commands.add(args);
}

class _FakeVideoController extends Fake implements VideoController {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  tearDown(() async {
    LocalMediaProxyRelayCache.clear();
    RuleKeyVaultService.instance.debugFetchOverride = null;
    WarmPlayerSlot.instance.debugFactoryOverride = null;
    WarmPlayerSlot.instance.clear();
    await LocalMediaProxyService.instance.stop();
  });

  group('Phase 1: batched setup & external audio guard', () {
    test('configurePlayerExternalAudio skips clr unless external audio was attached', () async {
      final platform = _CmdRecordingPlatform();
      final player = Player(platformPlayer: platform);

      await configurePlayerExternalAudio(player, audioUrl: null);
      expect(platform.commands, isEmpty);

      await configurePlayerExternalAudio(player, audioUrl: 'https://cdn.example/a.m4s');
      expect(platform.commands.length, 2);
      expect(platform.commands[0], ['change-list', 'audio-files', 'clr', '']);
      expect(platform.commands[1], ['change-list', 'audio-files', 'append', 'https://cdn.example/a.m4s']);

      await configurePlayerExternalAudio(player, audioUrl: null);
      expect(platform.commands.length, 3);
      expect(platform.commands[2], ['change-list', 'audio-files', 'clr', '']);

      await configurePlayerExternalAudio(player, audioUrl: null);
      expect(platform.commands.length, 3);
    });

    test('buildDeepCloudStreamingProperties tightens live probe budget without altering VOD', () {
      final live = buildDeepCloudStreamingProperties(isMobile: false, isWindows: true, isLiveStream: true);
      expect(live['demuxer-lavf-probesize'], '524288');
      expect(live['demuxer-lavf-analyzeduration'], '0.6');

      final vod = buildDeepCloudStreamingProperties(isMobile: false, isWindows: true, isLiveStream: false);
      expect(vod['demuxer-lavf-probesize'], '1048576');
      expect(vod['demuxer-lavf-analyzeduration'], '1.2');
    });
  });

  group('Phase 2: LocalMediaProxyRelayCache & prewarm-to-proxy relay', () {
    test('enforces 6MB total cap, 30s TTL, consume-once, and skips sensitive/live URLs', () {
      final t0 = DateTime(2026, 12, 11, 10, 0, 0);
      LocalMediaProxyRelayCache.put(
        url: 'https://cdn.example/token.ts?auth_key=123',
        bytes: Uint8List(1024),
        contentType: 'video/mp2t',
        now: t0,
      );
      LocalMediaProxyRelayCache.put(
        url: 'http://120.198.95.220/live/1.ts',
        bytes: Uint8List(1024),
        contentType: 'video/mp2t',
        now: t0,
      );
      expect(LocalMediaProxyRelayCache.entryCount, 0);

      for (var i = 0; i < 4; i++) {
        LocalMediaProxyRelayCache.put(
          url: 'https://cdn.example/seg$i.ts',
          bytes: Uint8List(2 * 1024 * 1024),
          contentType: 'video/mp2t',
          now: t0,
        );
      }
      expect(LocalMediaProxyRelayCache.totalBytes, lessThanOrEqualTo(LocalMediaProxyRelayCache.maxTotalBytes));
      expect(LocalMediaProxyRelayCache.take('https://cdn.example/seg0.ts', now: t0), isNull);

      final hit = LocalMediaProxyRelayCache.take('https://cdn.example/seg1.ts', now: t0);
      expect(hit, isNotNull);
      expect(hit!.bytes.length, 2 * 1024 * 1024);
      expect(LocalMediaProxyRelayCache.take('https://cdn.example/seg1.ts', now: t0), isNull);
    });

    test('prewarmM3u8Segments relays VOD M3U8 + first segment to LocalMediaProxyService with 0 extra hits', () async {
      var m3u8Hits = 0;
      var seg0Hits = 0;
      final seg0Bytes = List<int>.generate(4096, (i) => (i * 3) & 0xFF);

      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => upstream.close(force: true));
      upstream.listen((req) async {
        if (req.uri.path == '/vod.m3u8') {
          m3u8Hits++;
          req.response.statusCode = 200;
          req.response.headers.set('content-type', 'application/vnd.apple.mpegurl');
          req.response.write('#EXTM3U\n#EXT-X-TARGETDURATION:6\n#EXTINF:5.0,\nseg0.ts\n#EXT-X-ENDLIST\n');
          await req.response.close();
          return;
        }
        if (req.uri.path == '/seg0.ts') {
          seg0Hits++;
          req.response.statusCode = 200;
          req.response.headers.set('content-type', 'video/mp2t');
          req.response.headers.set('content-length', '${seg0Bytes.length}');
          req.response.add(seg0Bytes);
          await req.response.close();
          return;
        }
        req.response.statusCode = 404;
        await req.response.close();
      });

      final m3u8Url = 'http://127.0.0.1:${upstream.port}/vod.m3u8';
      await VideoFastLoaderService.instance.prewarmM3u8Segments(m3u8Url, segmentCount: 1);
      expect(m3u8Hits, 1);
      expect(seg0Hits, 1);

      final proxyUrl = await LocalMediaProxyService.instance.buildProxyUrl(m3u8Url);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));

      final mReq = await client.getUrl(Uri.parse(proxyUrl));
      final mRes = await mReq.close();
      final mBody = await mRes.transform(const SystemEncoding().decoder).join();
      expect(mRes.statusCode, 200);
      expect(m3u8Hits, 1);

      final segProxyLine = mBody.split('\n').firstWhere((l) => l.contains('seg0.ts')).trim();
      final sReq = await client.getUrl(Uri.parse(segProxyLine));
      final sRes = await sReq.close();
      final receivedSeg = <int>[];
      await for (final c in sRes) {
        receivedSeg.addAll(c);
      }
      expect(sRes.statusCode, 200);
      expect(receivedSeg, seg0Bytes);
      expect(seg0Hits, 1);
    });
  });

  group('Closing Sprint S1-S3: hygiene, probe relay & WarmPlayerSlot', () {
    test('NativeAgentBridge.syncDynamicShortcuts skips channel invocation on non-mobile', () async {
      if (Platform.isAndroid || Platform.isIOS) return;
      var channelCalled = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(NativeAgentBridge.channel, (_) async {
        channelCalled = true;
        return null;
      });
      addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(NativeAgentBridge.channel, null));

      await NativeAgentBridge.instance.syncDynamicShortcuts();
      expect(channelCalled, isFalse);
    });

    test('RuleKeyVaultService.syncVault cancels remaining mirrors after first valid payload', () async {
      CancelToken? seenToken;
      var callCount = 0;
      RuleKeyVaultService.instance.debugFetchOverride = (url, token) async {
        callCount++;
        seenToken = token;
        if (callCount == 1) {
          return '{"evalPrivateJS":{"keys":["vault_test_key"]}}';
        }
        await Future<void>.delayed(const Duration(milliseconds: 200));
        return null;
      };

      final ok = await RuleKeyVaultService.instance.syncVault(force: true);
      expect(ok, isTrue);
      expect(seenToken?.isCancelled, isTrue);
      expect(RuleKeyVaultService.instance.evalPrivateKeys, contains('vault_test_key'));
    });

    test('RacingQualityPolicy.probeHttpStream relays complete media M3U8 but skips master M3U8', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        req.response.statusCode = 200;
        req.response.headers.set('content-type', 'application/vnd.apple.mpegurl');
        if (req.uri.path == '/media.m3u8') {
          req.response.write('#EXTM3U\n#EXTINF:5.0,\nseg0.ts\n#EXT-X-ENDLIST\n');
        } else {
          req.response.write('#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=800000\nsub.m3u8\n');
        }
        await req.response.close();
      });

      final dio = Dio();
      final mediaUrl = 'http://127.0.0.1:${server.port}/media.m3u8';
      final mediaProbe = await RacingQualityPolicy.probeHttpStream(dio, mediaUrl, const {}, CancelToken());
      expect(mediaProbe.statusCode, 200);
      final relayed = LocalMediaProxyRelayCache.take(mediaUrl);
      expect(relayed, isNotNull);
      expect(String.fromCharCodes(relayed!.bytes), contains('seg0.ts'));

      final masterUrl = 'http://127.0.0.1:${server.port}/master.m3u8';
      await RacingQualityPolicy.probeHttpStream(dio, masterUrl, const {}, CancelToken());
      expect(LocalMediaProxyRelayCache.take(masterUrl), isNull);
    });

    test('WarmPlayerSlot yields pre-created clean slot once and never recycles dirty instances', () async {
      var created = 0;
      WarmPlayerSlot.instance.debugFactoryOverride = () {
        created++;
        return (player: Player(platformPlayer: _CmdRecordingPlatform()), controller: _FakeVideoController());
      };

      await WarmPlayerSlot.instance.warmUp();
      expect(created, 1);
      expect(WarmPlayerSlot.instance.hasWarmSlot, isTrue);

      final first = WarmPlayerSlot.instance.takeWarm();
      expect(first, isNotNull);
      expect(WarmPlayerSlot.instance.hasWarmSlot, isFalse);
      expect(WarmPlayerSlot.instance.takeWarm(), isNull);

      await WarmPlayerSlot.instance.warmUp();
      expect(created, 2);
      WarmPlayerSlot.instance.clear();
      expect(WarmPlayerSlot.instance.hasWarmSlot, isFalse);
    });
  });
}
