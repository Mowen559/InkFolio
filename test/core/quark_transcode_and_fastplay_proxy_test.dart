import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_episode_play_resolver.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_hiker_interop_helper.dart';
import 'package:deepcloud_mobile/core/player/hls_remux_helper.dart';
import 'package:deepcloud_mobile/core/player/local_media_proxy_fast_range_helper.dart';
import 'package:deepcloud_mobile/core/player/local_media_proxy_service.dart';
import 'package:deepcloud_mobile/core/player/player_recovery_coordinator.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/core/toolkits/netdisk_account_store.dart';
import 'package:deepcloud_mobile/core/toolkits/netdisk_share_browser_helper.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  sqfliteFfiInit();

  tearDown(() async {
    await LocalMediaProxyService.instance.stop();
  });

  group('#fastPlayMode# 标签剥离与多线程并发 Range 代理转发', () {
    test('parseFastPlayThreads / prepareMediaTarget 正确剥离标签并包装 fast_threads 参数', () async {
      const tagged = 'https://cdn.example.com/movie.mp4#isVideo=true##fastPlayMode##threads=10#';
      expect(LocalMediaProxyFastRangeHelper.parseFastPlayThreads(tagged), 10);
      expect(
        LocalMediaProxyFastRangeHelper.stripFastPlayTags('https://cdn.example.com/a.mp4#fastPlayMode##threads=10#'),
        'https://cdn.example.com/a.mp4',
      );
      expect(HikerActionParser.extractUrlAndHeaders(tagged).url, 'https://cdn.example.com/movie.mp4');

      final target = await PlayerRecoveryCoordinator.prepareMediaTarget(tagged);
      expect(target.proxied, isTrue);
      final proxyUri = Uri.parse(target.url);
      expect(proxyUri.queryParameters['url'], 'https://cdn.example.com/movie.mp4');
      expect(proxyUri.queryParameters['fast_threads'], '10');
    });

    test('支持 206 Partial Content 的大文件通过多线程 Range 并发按序拼接返回一致字节流', () async {
      const totalLen = 1350 * 1024;
      final payload = Uint8List.fromList(List<int>.generate(totalLen, (i) => (i * 31 + 7) & 0xFF));
      final recordedRanges = <String>[];

      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async => upstream.close(force: true));
      upstream.listen((req) async {
        final range = req.headers.value(HttpHeaders.rangeHeader);
        if (range != null && range.startsWith('bytes=')) {
          recordedRanges.add(range);
          final parsed = LocalMediaProxyFastRangeHelper.parseRangeRequestHeader(range);
          final start = parsed.start.clamp(0, totalLen - 1);
          final end = (parsed.end ?? (totalLen - 1)).clamp(start, totalLen - 1);
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.contentType = ContentType('video', 'mp4');
          req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$totalLen');
          req.response.contentLength = end - start + 1;
          req.response.add(payload.sublist(start, end + 1));
        } else {
          req.response.statusCode = HttpStatus.ok;
          req.response.contentLength = totalLen;
          req.response.add(payload);
        }
        await req.response.close();
      });

      await LocalMediaProxyService.instance.start();
      final proxyUrl = await LocalMediaProxyService.instance.buildProxyUrl(
        'http://127.0.0.1:${upstream.port}/video.mp4',
        fastThreads: 4,
      );

      final client = HttpClient();
      addTearDown(client.close);
      final req = await client.getUrl(Uri.parse(proxyUrl));
      final res = await req.close();
      expect(res.statusCode, HttpStatus.ok);
      expect(res.headers.contentLength, totalLen);
      final received = await res.fold<BytesBuilder>(BytesBuilder(), (b, d) => b..add(d));
      expect(received.toBytes(), equals(payload));
      expect(recordedRanges.length, greaterThanOrEqualTo(3));
      expect(recordedRanges.first, 'bytes=0-524287');
    });

    test('上游返回 200 无 Content-Range 时退化为普通单流转发而不触发并发分片', () async {
      final payload = Uint8List.fromList(List<int>.generate(4096, (i) => i & 0xFF));
      var requestCount = 0;
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async => upstream.close(force: true));
      upstream.listen((req) async {
        requestCount++;
        req.response.statusCode = HttpStatus.ok;
        req.response.contentLength = payload.length;
        req.response.add(payload);
        await req.response.close();
      });

      await LocalMediaProxyService.instance.start();
      final proxyUrl = await LocalMediaProxyService.instance.buildProxyUrl(
        'http://127.0.0.1:${upstream.port}/small.mp4',
        fastThreads: 6,
      );

      final client = HttpClient();
      addTearDown(client.close);
      final res = await (await client.getUrl(Uri.parse(proxyUrl))).close();
      expect(res.statusCode, HttpStatus.ok);
      final bytes = await res.fold<BytesBuilder>(BytesBuilder(), (b, d) => b..add(d));
      expect(bytes.toBytes(), equals(payload));
      expect(requestCount, 1);
    });
  });

  group('夸克转码优先、原画共存与规则 urls 透传', () {
    late Directory tempDir;
    late Database testDb;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('quark_transcode_');
      testDb = await databaseFactoryFfi.openDatabase(
        p.join(tempDir.path, 'test.db'),
        options: OpenDatabaseOptions(
          version: 9,
          singleInstance: false,
          onCreate: DatabaseSchemaMigrator.createDB,
          onOpen: DatabaseSchemaMigrator.onOpen,
        ),
      );
      AppDatabase.instance.setDatabaseForTesting(testDb);
      await NetdiskAccountStore.saveAccount('quark', '__puus=init_ck');
    });

    tearDown(() async {
      AppDatabase.instance.setDatabaseForTesting(null);
      await testDb.close();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    Dio buildMockQuarkDio({required List<Map<String, dynamic>> videoList, String? downloadUrl}) {
      final dio = Dio();
      dio.httpClientAdapter = _SimpleQuarkAdapter((opts) async {
        final uri = opts.uri.toString();
        if (uri.contains('/share/sharepage/token')) {
          return {'data': {'stoken': 'stk_ok', 'title': '凡人修仙传'}};
        }
        if (uri.contains('/file/download')) {
          final fids = List<String>.from((opts.data as Map)['fids'] as List);
          if (fids.contains('saved_1') && downloadUrl != null && downloadUrl.isNotEmpty) {
            return {'data': [{'download_url': downloadUrl}]};
          }
          return {'status': 41001, 'message': 'file not found'};
        }
        if (uri.contains('/file/v2/play')) {
          final f = (opts.data as Map)['fid'];
          if (f == 'saved_1') return {'data': {'video_list': videoList}};
          return {'status': 41001, 'message': 'file not found'};
        }
        if (uri.contains('/share/sharepage/save')) {
          return {'data': {'task_id': 'tk_1'}};
        }
        if (uri.contains('/task')) {
          return {'data': {'status': 2, 'save_as': {'save_as_top_fids': ['saved_1']}}};
        }
        if (uri.contains('/file/delete')) {
          return {'status': 0};
        }
        return {};
      });
      return dio;
    }

    test('普通视频存在转码流时过滤 accessable=false，优先返回最高转码清晰度并共存原画线路', () async {
      final dio = buildMockQuarkDio(
        downloadUrl: 'https://dl-pc.drive.quark.cn/raw.mp4',
        videoList: [
          {'resolution': '4k', 'accessable': false, 'video_info': {'url': 'https://cdn/4k-locked.m3u8'}},
          {'resolution': 'normal', 'accessable': true, 'video_info': {'url': 'https://cdn/normal.m3u8'}},
          {'resolution': 'super', 'accessable': true, 'video_info': {'url': 'https://cdn/super.m3u8'}},
        ],
      );

      final res = await NetdiskShareBrowserHelper.resolveFilePlay(
        'https://pan.quark.cn/s/2da98587ebf8',
        dio,
        fid: 'share_fid_1',
        shareFidToken: 'tok_1',
        stoken: 'stk_ok',
      );
      expect(res['url'], 'https://cdn/super.m3u8');
      expect((res['headers'] as Map)['User-Agent'], 'LogStatistic');
      final urls = res['urls'] as List;
      expect(urls.map((e) => e['name']).toList(), ['超清', '普清', '原画']);
      expect(urls.last['url'], 'https://dl-pc.drive.quark.cn/raw.mp4#fastPlayMode##threads=8#');

      final orig = await NetdiskShareBrowserHelper.resolveFilePlay(
        'https://pan.quark.cn/s/2da98587ebf8',
        dio,
        fid: 'share_fid_1',
        shareFidToken: 'tok_1',
        stoken: 'stk_ok',
        preferOriginal: true,
      );
      expect(orig['url'], 'https://dl-pc.drive.quark.cn/raw.mp4#fastPlayMode##threads=8#');
    });

    test('DslHikerInteropHelper.encodeMultiSourcePayload 与 quark-admin 规则完整透传清晰度名称与请求头', () async {
      final payloadJson = DslHikerInteropHelper.encodeMultiSourcePayload(
        [
          {'name': '超清', 'url': 'https://cdn/super.m3u8'},
          {'name': '原画', 'url': 'https://dl-pc.drive.quark.cn/raw.mp4#fastPlayMode##threads=8#'},
        ],
        'https://cdn/super.m3u8',
        fallbackHeaders: const {'Cookie': '__puus=ck', 'User-Agent': 'LogStatistic'},
      );
      final decoded = jsonDecode(payloadJson) as Map<String, dynamic>;
      expect(decoded['names'], ['超清', '原画']);
      expect((decoded['urls'] as List).first, contains('User-Agent=LogStatistic'));

      final parsed = HikerActionParser.parsePlaybackPayload(payloadJson);
      expect(parsed.length, 2);
      expect(parsed.first.label, '超清');
      expect(parsed.last.label, '原画');
      expect(parsed.last.url, 'https://dl-pc.drive.quark.cn/raw.mp4');
      expect(parsed.last.headers['User-Agent'], 'LogStatistic');

      DslEpisodePlayResolver.debugBareNetdiskResolverOverride = (rawUrl, {String passcode = ''}) async => {
        'url': 'https://cdn/super.m3u8',
        'urls': [
          {'name': '超清', 'url': 'https://cdn/super.m3u8', 'headers': {'User-Agent': 'LogStatistic'}},
          {'name': '原画', 'url': 'https://dl-pc.drive.quark.cn/raw.mp4#fastPlayMode##threads=8#', 'headers': {'User-Agent': 'LogStatistic'}},
        ],
      };
      addTearDown(() => DslEpisodePlayResolver.debugBareNetdiskResolverOverride = null);
      final bareEntries = await DslEpisodePlayResolver.resolveEntries(
        const HikerPlaybackEntry(label: '网盘', url: 'https://pan.quark.cn/s/2da98587ebf8'),
        pageParams: const {},
      );
      expect(bareEntries.length, 2);
      expect(bareEntries.first.label, '超清');
      expect(bareEntries.last.label, '原画');
      expect(bareEntries.last.url, 'https://dl-pc.drive.quark.cn/raw.mp4');
    });

    test('分享 /file/download 直出链接时仍临时转存拉取转码流，且单原画保留真实线路名', () async {
      final dio = Dio();
      dio.httpClientAdapter = _SimpleQuarkAdapter((opts) async {
        final uri = opts.uri.toString();
        if (uri.contains('/share/sharepage/token')) return {'data': {'stoken': 'stk_ok'}};
        if (uri.contains('/file/download')) {
          return {'data': [{'download_url': 'https://dl-pc-zb-j.drive.quark.cn/177.mkv'}]};
        }
        if (uri.contains('/share/sharepage/save')) return {'data': {'task_id': 'tk_1'}};
        if (uri.contains('/task')) return {'data': {'status': 2, 'save_as': {'save_as_top_fids': ['saved_177']}}};
        if (uri.contains('/file/v2/play')) {
          final f = (opts.data as Map)['fid'];
          if (f == 'saved_177') {
            return {'data': {'video_list': [{'resolution': '4k', 'accessable': true, 'video_info': {'url': 'https://cdn/177_4k.m3u8'}}]}};
          }
          return {'status': 41001};
        }
        if (uri.contains('/file/delete')) return {'status': 0};
        return {};
      });

      final res = await NetdiskShareBrowserHelper.resolveFilePlay(
        'https://pan.quark.cn/s/2da98587ebf8',
        dio,
        fid: 'share_177',
        shareFidToken: 'tok_177',
        stoken: 'stk_ok',
      );
      expect(res['url'], 'https://cdn/177_4k.m3u8');
      expect((res['urls'] as List).map((e) => e['name']).toList(), ['4K', '原画']);

      final singleOrig = DslHikerInteropHelper.encodeMultiSourcePayload(
        const [{'name': '原画', 'url': 'https://dl-pc-zb-j.drive.quark.cn/177.mkv#fastPlayMode##threads=8#'}],
        '',
      );
      final parsedOrig = HikerActionParser.parsePlaybackPayload(singleOrig);
      expect(parsedOrig.single.label, '原画');

      final hdrs = <String, String>{
        'Cookie': '__puus=abc',
        'Referer': 'https://pan.quark.cn/',
        'User-Agent': 'LogStatistic',
      };
      var calls = 0;
      final status = await HlsRemuxHelper.openWithQuark412Fallback<int>(
        targetUri: Uri.parse('https://dl-pc-zb-j.drive.quark.cn/177.mkv'),
        requestHeaders: hdrs,
        open: () async => (++calls) <= 3 ? 403 : 206,
        statusCodeOf: (s) => s,
        discard: (_) {},
      );
      expect(status, 206);
      expect(calls, 4);
      expect(hdrs.containsKey('Referer'), isFalse);
    });
  });
}

class _SimpleQuarkAdapter implements HttpClientAdapter {
  _SimpleQuarkAdapter(this.handler);
  final Future<Map<String, dynamic>> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<List<int>>? requestStream, Future<void>? cancelFuture) async {
    return ResponseBody.fromString(
      jsonEncode(await handler(options)),
      200,
      headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
    );
  }

  @override
  void close({bool force = false}) {}
}
