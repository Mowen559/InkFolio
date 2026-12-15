import 'dart:convert';
import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/core/config/sponsor_config_service.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/util/cache_manager_service.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/sponsor_author_page.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => '.',
    );
  });

  tearDown(() {
    CloudAuthService.instance.dio.interceptors.clear();
    SponsorConfigService.instance.resetForTesting();
  });

  final samplePngBytes = Uint8List.fromList([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
    0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
    0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
    0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
    0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
    0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
    0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
    0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
    0x42, 0x60, 0x82,
  ]);

  test('云端赞赏二维码按版本哈希下载一次，写入持久化表且不被清缓存清除', () async {
    var qrDownloadCount = 0;

    CloudAuthService.instance.dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) {
        if (options.uri.path == '/api/v1/system/public/sponsor') {
          handler.resolve(Response(
            requestOptions: options,
            statusCode: 200,
            data: {
              'code': '200',
              'data': {
                'enabled': true,
                'title': '云端爱发电码',
                'badge': '爱发电',
                'subtitle': '云端下发致谢语',
                'scanHint': '扫码支持深云创作',
                'homepageUrl': 'https://afdian.com/a/mowen',
                'hasCloudQr': true,
                'qrVersion': 'ver1234567890abcd',
              },
            },
          ));
          return;
        }
        if (options.uri.path == '/api/v1/system/public/sponsor/qr') {
          qrDownloadCount++;
          handler.resolve(Response<List<int>>(
            requestOptions: options,
            statusCode: 200,
            data: samplePngBytes,
          ));
          return;
        }
        handler.resolve(Response(requestOptions: options, statusCode: 200, data: {'code': '200', 'data': {}}));
      },
    ));

    // 1. 首次同步下载一次并持久化至 AppDatabase
    final first = await SponsorConfigService.instance.syncFromCloud(persistCache: true);
    expect(first.qrBytes, equals(samplePngBytes));
    expect(qrDownloadCount, equals(1));

    // 2. 相同 qrVersion 再次同步不会重复下载图片
    final second = await SponsorConfigService.instance.syncFromCloud(persistCache: true);
    expect(second.qrBytes, equals(samplePngBytes));
    expect(qrDownloadCount, equals(1));

    // 3. 模拟用户一键清理全端可挥发缓存后，持久化赞赏二维码仍完好保留并可从数据库恢复
    await CacheManagerService.instance.clearAllCaches();
    SponsorConfigService.instance.resetForTesting();
    final hydrated = await SponsorConfigService.instance.hydrateLocalCache();
    expect(hydrated.qrBytes, equals(samplePngBytes));
    expect(hydrated.homepageUrl, equals('https://afdian.com/a/mowen'));
    final rawVar = await AppDatabase.instance.getVar(SponsorConfigService.cacheStorageKey);
    expect(rawVar, contains(base64Encode(samplePngBytes)));
  });

  testWidgets('SponsorAuthorPage 优先渲染云端持久缓存二维码并支持点击直跳爱发电主页', (tester) async {
    SponsorConfigService.instance.setForTesting(SponsorConfigSnapshot(
      enabled: true,
      title: '云端爱发电码',
      badge: '爱发电',
      subtitle: '感谢支持',
      scanHint: '扫码发电',
      homepageUrl: 'https://afdian.com/a/mowen',
      hasCloudQr: true,
      qrVersion: 'v1',
      qrBytes: samplePngBytes,
    ));

    final launched = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: SponsorAuthorPage(
        launcherOverride: (uri) async {
          launched.add(uri.toString());
          return true;
        },
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('云端爱发电码'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sponsor_open_homepage_btn')));
    await tester.pumpAndSettle();
    expect(launched, equals(['https://afdian.com/a/mowen']));
  });
}
