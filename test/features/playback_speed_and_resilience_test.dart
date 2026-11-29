import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:deepcloud_mobile/core/database/variable_dao.dart';
import 'package:deepcloud_mobile/core/engine/hiker_http_executor.dart';
import 'package:deepcloud_mobile/core/engine/hiker_network_bridge.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_storage_bridge.dart';
import 'package:deepcloud_mobile/core/network/hybrid_cookie_bridge.dart';
import 'package:deepcloud_mobile/core/player/hiker_media_action.dart';
import 'package:deepcloud_mobile/core/player/hiker_web_proxy_service.dart';
import 'package:deepcloud_mobile/core/player/player_recovery_coordinator.dart';
import 'package:deepcloud_mobile/core/player/racing_quality_policy.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  tearDown(() {
    HikerHttpExecutor.instance.resetHostFailureCount('127.0.0.1');
    HikerHttpExecutor.instance.resetHostFailureCount('localhost');
    HybridCookieBridge.instance.clear();
    HikerWebProxyService.instance.clearAll();
    clearHikerMediaActionCache();
  });

  group('1. @lazyRule 零冗余详情页预请求验证', () {
    test('执行 @lazyRule 时禁止隐式抓取 detailUrl，直接 Isolate 内求值返回', () async {
      var detailRequests = 0;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((req) async {
        detailRequests++;
        req.response
          ..statusCode = 200
          ..write('<html>should not be prefetched</html>');
        await req.response.close();
      });

      final detailUrl = 'http://127.0.0.1:${server.port}/detail/42';
      final rule = HikerRule(
        id: 'lazy_zero_prefetch_test',
        title: 'LazyZeroPrefetchTest',
        url: detailUrl,
      );

      final resolved = await resolveHikerMediaAction(
        'https://cdn.example.com/stream_1@lazyRule=.js:input + ".m3u8"',
        ruleTitle: rule.title,
        rule: rule,
        detailUrl: detailUrl,
        bypassCache: true,
      );

      expect(resolved, equals('https://cdn.example.com/stream_1.m3u8'));
      expect(detailRequests, equals(0));
    });
  });

  group('2. HikerHttpExecutor 瞬断自动重试与 3-Strike 域名熔断保护', () {
    test('单次连接意外断开时自动直连重试恢复成功且不拉黑域名', () async {
      var hits = 0;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((req) async {
        hits++;
        if (hits == 1) {
          final sock = await req.response.detachSocket(writeHeaders: false);
          sock.destroy();
          return;
        }
        req.response
          ..statusCode = 200
          ..write('retried-ok');
        await req.response.close();
      });

      final body = await HikerHttpExecutor.instance.executeFetch(
        rawUrl: 'http://127.0.0.1:${server.port}/flaky',
        timeoutMs: 3000,
      );

      expect(body, equals('retried-ok'));
      expect(hits, equals(2));
      expect(HikerNetworkBridge.isHostBlocked('127.0.0.1'), isFalse);
    });

    test('连续失败 1~2 次不拉黑域名，第 3 次连续失败才触发熔断', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((req) async {
        final sock = await req.response.detachSocket(writeHeaders: false);
        sock.destroy();
      });

      final url = 'http://127.0.0.1:${server.port}/always-drop';
      await HikerHttpExecutor.instance.executeFetch(rawUrl: url, timeoutMs: 2500);
      expect(HikerNetworkBridge.isHostBlocked('127.0.0.1'), isFalse);

      await HikerHttpExecutor.instance.executeFetch(rawUrl: url, timeoutMs: 2500);
      expect(HikerNetworkBridge.isHostBlocked('127.0.0.1'), isFalse);

      await HikerHttpExecutor.instance.executeFetch(rawUrl: url, timeoutMs: 2500);
      expect(HikerNetworkBridge.isHostBlocked('127.0.0.1'), isTrue);

      HikerHttpExecutor.instance.resetHostFailureCount('127.0.0.1');
      expect(HikerNetworkBridge.isHostBlocked('127.0.0.1'), isFalse);
    });
  });

  group('3. 多线测速 Range 拒收降级与 RaceQualityArbiter 仲裁优化', () {
    for (final rejectCode in [403, 405, 416]) {
      test('CDN 对 Range 探针返回 $rejectCode 时自动降级无 Range 请求并放行', () async {
        var sawRange = false;
        var sawNoRange = false;
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(server.close);
        server.listen((req) async {
          if (req.headers.value('range') != null) {
            sawRange = true;
            req.response.statusCode = rejectCode;
            await req.response.close();
            return;
          }
          sawNoRange = true;
          req.response
            ..statusCode = 200
            ..headers.set('content-type', 'video/mp2t')
            ..add(List<int>.filled(1024, 0x47));
          await req.response.close();
        });

        final probe = await RacingQualityPolicy.probeHttpStream(
          Dio(),
          'http://127.0.0.1:${server.port}/live.ts',
          const {},
          CancelToken(),
        );

        expect(sawRange, isTrue);
        expect(sawNoRange, isTrue);
        expect(probe.statusCode, equals(200));
        expect(
          RacingQualityPolicy.isValidMediaProbeResponse(
            probe.statusCode,
            probe.data,
            contentType: probe.contentType,
          ),
          isTrue,
        );
      });
    }

    test('RaceQualityArbiter: 1080P(600) 无视未标注画质的在途项立即胜出，720P(450) 等待宽限窗', () async {
      String? winner1080;
      final arbiterHigh = RaceQualityArbiter<String>(
        graceWindowMs: 200,
        onWinner: (w) => winner1080 = w,
      );
      final idx1080 = arbiterHigh.addCandidate('1080p', 600);
      arbiterHigh.addCandidate('unknown', 0, unresolved: true);
      arbiterHigh.sealCandidates();
      arbiterHigh.markSuccess(idx1080);
      expect(winner1080, equals('1080p'));

      String? winner720;
      final arbiterMid = RaceQualityArbiter<String>(
        graceWindowMs: 40,
        onWinner: (w) => winner720 = w,
      );
      final idx720 = arbiterMid.addCandidate('720p', 450);
      arbiterMid.addCandidate('unknown', 0, unresolved: true);
      arbiterMid.sealCandidates();
      arbiterMid.markSuccess(idx720);
      expect(winner720, isNull);
      await Future.delayed(const Duration(milliseconds: 60));
      expect(winner720, equals('720p'));
    });
  });

  group('4. PlayerRecoveryCoordinator 分级自愈、Cookie 补齐与代理改写测试', () {
    test('shouldBypassMidPlaySwallow 放行致命网络/解码报错，过滤字幕噪声', () {
      expect(PlayerRecoveryCoordinator.shouldBypassMidPlaySwallow('HTTP 403 Forbidden'), isTrue);
      expect(PlayerRecoveryCoordinator.shouldBypassMidPlaySwallow('End of file reached'), isTrue);
      expect(PlayerRecoveryCoordinator.shouldBypassMidPlaySwallow('d3d11 hwdec init failed'), isTrue);
      expect(PlayerRecoveryCoordinator.shouldBypassMidPlaySwallow('subtitle packet decode error'), isFalse);
      expect(PlayerRecoveryCoordinator.shouldBypassMidPlaySwallow(''), isFalse);
    });

    test('decideRecoveryStep 按 软解 -> 本地代理 -> 备线 -> 有限冷却lazy刷新 升级', () {
      final tracker = EpisodeRecoveryTracker();
      final t0 = DateTime(2026, 1, 1, 12, 0, 0);

      expect(
        PlayerRecoveryCoordinator.decideRecoveryStep(
          errorText: 'mediacodec hwdec failed',
          activeUrl: 'https://cdn.example.com/a.mp4',
          tracker: tracker,
          hasRemainingTracksOrBackups: true,
          hasLazyAction: true,
          now: t0,
        ),
        equals(RecoveryStep.softwareDecodeFallback),
      );
      tracker.hasTriedSwDecode = true;

      expect(
        PlayerRecoveryCoordinator.decideRecoveryStep(
          errorText: 'HTTP error 403 Forbidden',
          activeUrl: 'https://cdn.example.com/a.mp4',
          tracker: tracker,
          hasRemainingTracksOrBackups: true,
          hasLazyAction: true,
          now: t0,
        ),
        equals(RecoveryStep.localProxyFallback),
      );
      tracker.hasTriedProxyFallback = true;

      expect(
        PlayerRecoveryCoordinator.decideRecoveryStep(
          errorText: 'HTTP error 403 Forbidden',
          activeUrl: 'http://127.0.0.1:18080/proxy',
          tracker: tracker,
          hasRemainingTracksOrBackups: true,
          hasLazyAction: true,
          now: t0,
        ),
        equals(RecoveryStep.failoverTrackOrBackup),
      );

      expect(
        PlayerRecoveryCoordinator.decideRecoveryStep(
          errorText: 'Connection timed out',
          activeUrl: 'https://cdn.example.com/a.mp4',
          tracker: tracker,
          hasRemainingTracksOrBackups: false,
          hasLazyAction: true,
          now: t0,
        ),
        equals(RecoveryStep.refreshLazyUrl),
      );
      tracker.markLazyRefreshAttempted(t0);

      // 冷却窗口 5 秒内拒绝重复刷新，超过冷却期可触发第 2 次，第 2 次后彻底阻断
      expect(tracker.canRetryLazyRefresh(t0.add(const Duration(seconds: 2))), isFalse);
      final t1 = t0.add(const Duration(seconds: 6));
      expect(tracker.canRetryLazyRefresh(t1), isTrue);
      tracker.markLazyRefreshAttempted(t1);
      expect(tracker.canRetryLazyRefresh(t1.add(const Duration(seconds: 10))), isFalse);
    });

    test('enrichPlaybackHeaders 补齐会话 Cookie 与默认 UA，prepareMediaTarget 自动包装 png2Ts 规则', () async {
      HybridCookieBridge.instance.saveCookie('media.example.com', 'sid=xyz789');
      final headers = PlayerRecoveryCoordinator.enrichPlaybackHeaders(
        'https://media.example.com/play.m3u8;{Referer@https://ref.example.com/}',
        const {},
      );
      expect(headers['Cookie'], equals('sid=xyz789'));
      expect(headers['Referer'], equals('https://ref.example.com/'));
      expect(headers['User-Agent'], isNotEmpty);

      HikerWebProxyService.instance.addRule('png_ts_test', {
        'pattern': 'fake-png-cdn.example.com',
        'png2Ts': true,
      });
      final proxied = await PlayerRecoveryCoordinator.prepareMediaTarget(
        'https://fake-png-cdn.example.com/seg1.m3u8',
      );
      expect(proxied.proxied, isTrue);
      expect(PlayerRecoveryCoordinator.isLoopbackProxyUrl(proxied.url), isTrue);

      final direct = await PlayerRecoveryCoordinator.prepareMediaTarget(
        'https://normal-cdn.example.com/video.mp4',
      );
      expect(direct.proxied, isFalse);
      expect(direct.url, equals('https://normal-cdn.example.com/video.mp4'));
    });

    test('clearRulePlayCachesForUrl 清理命中失效播放地址的站点与内存缓存，并保留常规设置', () async {
      final db = await databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, _) async {
            await db.execute('''
              CREATE TABLE hk_storage (
                storage_key TEXT PRIMARY KEY,
                storage_value TEXT,
                update_time INTEGER,
                updated_at INTEGER DEFAULT 0,
                is_deleted INTEGER DEFAULT 0,
                device_id TEXT DEFAULT ''
              )
            ''');
          },
        ),
      );
      addTearDown(() async {
        HikerStorageBridge.clearMemoryCache();
        await db.close();
      });

      final dao = VariableDao(() async => db);
      const expiredCdn = 'https://v3-colds.douyinvod.com/abc/6b0811be/video/tos/stream/';
      await dao.putVar('全看网@qkw_play_v2_1fde', expiredCdn);
      await dao.putVar('my:全看网:qkw_play_v2_1fde', expiredCdn);
      await dao.putVar('全看网@qkw_line', '0');
      await dao.putVar('他规@qkw_play_v2_1fde', expiredCdn);

      final wrappedProxyUrl =
          'http://127.0.0.1:19896/proxy?url=${Uri.encodeComponent(expiredCdn)}&headers=%7B%7D';
      final deleted = await dao.clearRulePlayCachesForUrl(
        '全看网',
        ['$wrappedProxyUrl#isVideo=true#'],
      );

      expect(deleted, 2);
      expect(await dao.getVar('全看网@qkw_play_v2_1fde'), isNull);
      expect(await dao.getVar('my:全看网:qkw_play_v2_1fde'), isNull);
      expect(HikerStorageBridge.getMyVar('全看网@qkw_play_v2_1fde'), isEmpty);
      expect(HikerStorageBridge.getMyVar('my:全看网:qkw_play_v2_1fde'), isEmpty);
      expect(await dao.getVar('全看网@qkw_line'), '0');
      expect(await dao.getVar('他规@qkw_play_v2_1fde'), expiredCdn);
    });
  });
}
