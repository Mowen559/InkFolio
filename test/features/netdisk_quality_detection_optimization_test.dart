import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/player/m3u8_quality_service.dart';
import 'package:deepcloud_mobile/core/player/racing_quality_policy.dart';
import 'package:deepcloud_mobile/core/toolkits/netdisk_account_store.dart';
import 'package:deepcloud_mobile/core/toolkits/netdisk_share_resolver.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _MockAlipanAdapter implements HttpClientAdapter {
  final Future<Map<String, dynamic>> Function(RequestOptions opts) handler;
  _MockAlipanAdapter(this.handler);

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final data = await handler(options);
    return ResponseBody.fromString(
      jsonEncode(data),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }
}

void main() {
  group('画质检测优化与 Electron 对齐', () {
    test('formatResolutionLabel 支持 8K 与竖屏/宽银幕分辨率不误判', () {
      expect(M3u8QualityService.formatResolutionLabel(7680, 4320), '8K');
      expect(M3u8QualityService.formatResolutionLabel(3840, 2160), '4K');
      expect(M3u8QualityService.formatResolutionLabel(3840, 1608), '4K');
      expect(M3u8QualityService.formatResolutionLabel(3440, 1440), '2K');
      expect(M3u8QualityService.formatResolutionLabel(1920, 1080), '1080P');
      expect(M3u8QualityService.formatResolutionLabel(1080, 1920), '1080P');
      expect(M3u8QualityService.formatResolutionLabel(720, 1280), '720P');
      expect(M3u8QualityService.formatResolutionLabel(854, 480), '480P');
      expect(M3u8QualityService.formatResolutionLabel(640, 360), '360P');
    });

    test('准确识别网盘中英文画质档位并保持复合词与词边界正确', () {
      expect(M3u8QualityService.inferQualityFromHint(label: '超清'), '1080P');
      expect(M3u8QualityService.inferQualityFromHint(label: 'FHD'), '1080P');
      expect(M3u8QualityService.inferQualityFromHint(label: 'QHD'), '2K');
      expect(M3u8QualityService.inferQualityFromHint(label: '高清'), '720P');
      expect(M3u8QualityService.inferQualityFromHint(label: 'HD'), '720P');
      expect(M3u8QualityService.inferQualityFromHint(label: '普清'), '480P');
      expect(M3u8QualityService.inferQualityFromHint(label: '标清'), '480P');
      expect(M3u8QualityService.inferQualityFromHint(label: 'SD'), '480P');
      expect(M3u8QualityService.inferQualityFromHint(label: '流畅'), '360P');
      expect(M3u8QualityService.inferQualityFromHint(label: 'LD'), '360P');
      expect(M3u8QualityService.inferQualityFromHint(label: '原画'), '原画');
      expect(M3u8QualityService.inferQualityFromHint(label: '8K'), '8K');
      // 复合词与边界防误判
      expect(M3u8QualityService.inferQualityFromHint(label: '超清720P'), '720P');
      expect(M3u8QualityService.inferQualityFromHint(label: '4K原画'), '4K');
      expect(M3u8QualityService.inferQualityFromHint(label: '原画直链'), isNull);
      expect(
        M3u8QualityService.inferQualityFromHint(url: 'https://cdn.example/file_1080234.mp4'),
        isNull,
      );
      expect(
        M3u8QualityService.inferQualityFromHint(url: 'https://cdn.example/token_a4k9b.mp4'),
        isNull,
      );
    });

    test('独立「原画」在菜单展示、多画质判定、评分与解码回写中不被抹除', () {
      const quarkTracks = [
        M3u8Track(label: '4K', url: 'https://cdn/4k.m3u8', bandwidth: 0),
        M3u8Track(label: '超清', url: 'https://cdn/super.m3u8', bandwidth: 0),
        M3u8Track(label: '高清', url: 'https://cdn/high.m3u8', bandwidth: 0),
        M3u8Track(label: '普清', url: 'https://cdn/normal.m3u8', bandwidth: 0),
        M3u8Track(label: '流畅', url: 'https://cdn/low.m3u8', bandwidth: 0),
        M3u8Track(label: '原画', url: 'https://dl/raw.mp4', bandwidth: 0),
      ];
      expect(
        PlayerTrackQualityEnricher.formatMenuLabels(quarkTracks),
        ['4K', '1080P', '720P', '480P', '360P', '原画'],
      );
      expect(
        PlayerTrackQualityEnricher.hasMultipleQualityTiers(const [
          M3u8Track(label: '原画', url: 'https://dl/raw.mp4', bandwidth: 0),
          M3u8Track(label: '高清', url: 'https://cdn/high.m3u8', bandwidth: 0),
          M3u8Track(label: '流畅', url: 'https://cdn/low.m3u8', bandwidth: 0),
        ]),
        isTrue,
      );

      final s4k = RacingQualityPolicy.scoreCandidateQuality(label: '4K', url: 'https://cdn/4k.m3u8');
      final sOrig = RacingQualityPolicy.scoreCandidateQuality(label: '原画', url: 'https://dl/raw.mp4');
      final s1080 = RacingQualityPolicy.scoreCandidateQuality(label: '超清', url: 'https://cdn/super.m3u8');
      final s720 = RacingQualityPolicy.scoreCandidateQuality(label: '高清', url: 'https://cdn/high.m3u8');
      final s480 = RacingQualityPolicy.scoreCandidateQuality(label: '普清', url: 'https://cdn/normal.m3u8');
      final s360 = RacingQualityPolicy.scoreCandidateQuality(label: '流畅', url: 'https://cdn/low.m3u8');
      expect(s4k, greaterThan(sOrig));
      expect(sOrig, greaterThan(s1080));
      expect(s1080, greaterThan(s720));
      expect(s720, greaterThan(s480));
      expect(s480, greaterThan(s360));

      expect(
        M3u8QualityService.resolveDisplayBadgeLabel(
          trackLabel: '原画',
          videoWidth: 1920,
          videoHeight: 1080,
        ),
        '原画',
      );
      final synced = PlayerTrackQualityEnricher.applyDecodedDimensionsToTracks(
        tracks: quarkTracks,
        currentTrack: quarkTracks.last,
        width: 1920,
        height: 1080,
      );
      expect(synced.currentTrack?.label, '原画');
    });

    test('parseMasterPlaylist 支持 NAME 属性且未知变体回退自动画质', () {
      const master = '''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=0,NAME="FHD"
v1.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=0
v2.m3u8
''';
      final tracks = M3u8QualityService.instance.parseMasterPlaylist(
        master,
        'https://cdn.example.com/hls/master.m3u8?auth_key=xyz',
      );
      expect(tracks.map((t) => t.label).toList(), ['1080P', '自动画质']);
    });

    test('阿里云盘分享解析并发返回全部转码画质档位与原画', () async {
      sqfliteFfiInit();
      final tempDir = await Directory.systemTemp.createTemp('alipan_quality_');
      final testDb = await databaseFactoryFfi.openDatabase(
        p.join(tempDir.path, 'test.db'),
        options: OpenDatabaseOptions(
          version: 9,
          singleInstance: false,
          onCreate: DatabaseSchemaMigrator.createDB,
          onOpen: DatabaseSchemaMigrator.onOpen,
        ),
      );
      AppDatabase.instance.setDatabaseForTesting(testDb);
      addTearDown(() async {
        AppDatabase.instance.setDatabaseForTesting(null);
        await testDb.close();
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      await NetdiskAccountStore.saveAccount('alipan', 'mock_refresh_token');

      final dio = Dio();
      dio.httpClientAdapter = _MockAlipanAdapter((opts) async {
        final u = opts.uri.toString();
        if (u.contains('/v2/account/token')) return {'access_token': 'acc_ok'};
        if (u.contains('/get_share_token')) return {'share_token': 'st_ok'};
        if (u.contains('/list_by_share')) {
          return {
            'items': [
              {'file_id': 'f1', 'name': 'test.mkv', 'type': 'file', 'category': 'video'},
            ],
          };
        }
        if (u.contains('/get_share_link_download_url')) {
          return {'download_url': 'https://dl.alipan.com/raw.mkv'};
        }
        if (u.contains('/get_share_link_video_preview_play_info')) {
          return {
            'video_preview_play_info': {
              'live_transcoding_task_list': [
                {'template_id': 'SD', 'url': 'https://cdn.alipan.com/sd.m3u8'},
                {'template_id': 'HD', 'url': 'https://cdn.alipan.com/hd.m3u8'},
                {'template_id': 'FHD', 'url': 'https://cdn.alipan.com/fhd.m3u8'},
                {'template_id': 'QHD', 'url': 'https://cdn.alipan.com/qhd.m3u8'},
                {'template_id': 'LD', 'url': ''},
              ],
            },
          };
        }
        return {};
      });

      final res = await NetdiskShareResolver.resolveSharePlay(
        'https://www.alipan.com/s/share123',
        dio,
      );
      final urls = (res['urls'] as List).cast<Map<String, dynamic>>();
      expect(urls.map((e) => e['name']).toList(), ['2K', '1080P', '720P', '480P', '原画']);
      expect(res['url'].toString(), startsWith('https://cdn.alipan.com/qhd.m3u8'));
    });
  });
}
