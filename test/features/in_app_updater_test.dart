import 'dart:async';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/config/app_settings.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/updater/app_update_service.dart';
import 'package:deepcloud_mobile/core/updater/release_checksums.dart';
import 'package:deepcloud_mobile/core/updater/release_mirror.dart';
import 'package:deepcloud_mobile/core/updater/release_models.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/app_update_dialog.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/app_update_dialog_sections.dart';
import 'package:deepcloud_mobile/presentation/pages/sync_page.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  setUpAll(() async {
    await AppDatabase.instance.database;
    await AppSettings.instance.init();
  });

  tearDown(() {
    AppReleaseInfo.debugPlatformOverride = null;
    AppSettings.debugVarWriterOverride = null;
  });

  test('ReleaseAsset.classifyPlatform 精确识别 Windows/macOS/iOS/Android/鸿蒙 安装包', () {
    expect(ReleaseAsset.classifyPlatform('seacloud-windows-x64-v1.0.7.zip'), ReleasePlatform.windows);
    expect(ReleaseAsset.classifyPlatform('seacloud-win64-setup-v1.0.7.exe'), ReleasePlatform.windows);
    expect(ReleaseAsset.classifyPlatform('seacloud-macos-arm64-v1.0.7.dmg'), ReleasePlatform.macos);
    expect(ReleaseAsset.classifyPlatform('seacloud-darwin-v1.0.7.zip'), ReleasePlatform.macos);
    expect(ReleaseAsset.classifyPlatform('seacloud-ios-v1.0.7.ipa'), ReleasePlatform.ios);
    expect(ReleaseAsset.classifyPlatform('seacloud-android-arm64-v8a-v1.0.7.apk'), ReleasePlatform.android);
    expect(ReleaseAsset.classifyPlatform('seacloud-harmonyos-v1.0.7.hap'), ReleasePlatform.harmonyos);
    expect(ReleaseAsset.classifyPlatform('seacloud-ohos-release-v1.0.7.app'), ReleasePlatform.harmonyos);
  });

  test('ReleaseMirror.applyMirror 支持前缀规范化、防重复包装与直连剥离', () {
    const raw = 'https://github.com/Mowen559/seacloud/releases/download/v1.0.7/seacloud-android-v1.0.7.apk';

    final wrapped = ReleaseMirror.applyMirror(raw, 'ghfast.top');
    expect(wrapped, 'https://ghfast.top/$raw');

    final rewrapped = ReleaseMirror.applyMirror(wrapped, 'https://ghproxy.net/');
    expect(rewrapped, 'https://ghproxy.net/$raw');

    final direct = ReleaseMirror.applyMirror(rewrapped, '');
    expect(direct, raw);
  });

  test('SemverComparator 正确比较常规版本号、构建号与日期构建标签', () {
    expect(SemverComparator.compare('v1.0.7', 'v1.0.6+12'), 1);
    expect(SemverComparator.compare('1.0.6+13', 'v1.0.6+12'), 1);
    expect(SemverComparator.compare('1.0.6+12', 'v1.0.6+12'), 0);
    expect(SemverComparator.compare('v1.0.5', 'v1.0.6+12'), -1);
    expect(SemverComparator.compare('v1.1.0', 'v1.1.0+8037', remoteBuildNumber: 8038), 1);
    expect(SemverComparator.compare('v1.1.0+20261216', 'v1.1.0+8037'), 0);
    expect(SemverComparator.compare('v1.1.0+20261216', 'v1.1.0+8037', remoteBuildNumber: 8038), 1);
  });

  test('selectBestAsset 精确匹配 armeabi-v7a、arm64-v8a 与 Android TV 专用包', () {
    const release = AppReleaseInfo(
      tagName: 'v1.1.0',
      version: '1.1.0',
      title: 'v1.1.0',
      releaseNotes: '',
      publishedAt: '',
      htmlUrl: '',
      assets: [
        ReleaseAsset(name: 'MoHai-TV-universal-v1.1.0.apk', downloadUrl: 'u1', sizeBytes: 1, platform: ReleasePlatform.android, archHint: 'universal'),
        ReleaseAsset(name: 'MoHai-arm64-v8a-v1.1.0.apk', downloadUrl: 'u2', sizeBytes: 1, platform: ReleasePlatform.android, archHint: 'arm64'),
        ReleaseAsset(name: 'MoHai-armeabi-v7a-v1.1.0.apk', downloadUrl: 'u3', sizeBytes: 1, platform: ReleasePlatform.android, archHint: 'armv7'),
        ReleaseAsset(name: 'MoHai-universal-v1.1.0.apk', downloadUrl: 'u4', sizeBytes: 1, platform: ReleasePlatform.android, archHint: 'universal'),
      ],
    );
    expect(release.selectBestAsset(ReleasePlatform.android, preferredArch: 'armeabi-v7a')?.name, 'MoHai-armeabi-v7a-v1.1.0.apk');
    expect(release.selectBestAsset(ReleasePlatform.android, preferredArch: 'arm64-v8a')?.name, 'MoHai-arm64-v8a-v1.1.0.apk');
    expect(release.selectBestAsset(ReleasePlatform.android, preferredArch: 'arm64-v8a', isTv: true)?.name, 'MoHai-TV-universal-v1.1.0.apk');

    const splitTvRelease = AppReleaseInfo(
      tagName: 'v1.1.1',
      version: '1.1.1',
      title: 'v1.1.1',
      releaseNotes: '',
      publishedAt: '',
      htmlUrl: '',
      assets: [
        ReleaseAsset(name: 'MoHai-TV-arm64-v8a-v1.1.1.apk', downloadUrl: 'u1', sizeBytes: 1, platform: ReleasePlatform.android, archHint: 'arm64'),
        ReleaseAsset(name: 'MoHai-TV-armeabi-v7a-v1.1.1.apk', downloadUrl: 'u2', sizeBytes: 1, platform: ReleasePlatform.android, archHint: 'armv7'),
        ReleaseAsset(name: 'MoHai-arm64-v8a-v1.1.1.apk', downloadUrl: 'u3', sizeBytes: 1, platform: ReleasePlatform.android, archHint: 'arm64'),
      ],
    );
    expect(splitTvRelease.selectBestAsset(ReleasePlatform.android, preferredArch: 'armeabi-v7a', isTv: true)?.name, 'MoHai-TV-armeabi-v7a-v1.1.1.apk');
    expect(splitTvRelease.selectBestAsset(ReleasePlatform.android, preferredArch: 'arm64-v8a', isTv: true)?.name, 'MoHai-TV-arm64-v8a-v1.1.1.apk');
    expect(splitTvRelease.selectBestAsset(ReleasePlatform.android, preferredArch: '', isTv: true)?.name, 'MoHai-TV-arm64-v8a-v1.1.1.apk');
  });

  test('ReleaseChecksumsManifest 解析与 downloadAsset SHA-256 校验阻断及旧包清理', () async {
    final payload = Uint8List.fromList([0x4D, 0x5A, ...List<int>.generate(32 * 1024 - 2, (i) => i % 251)]);
    final expectedSha = sha256.convert(payload).toString();
    final manifest = ReleaseChecksumsManifest.parse(
      '# tag=v1.1.0\n# pubspec_version=1.1.0+8037\n# build_number=8037\n$expectedSha  MoHai-x64-v1.1.0.exe\n',
    );
    expect(manifest.buildNumber, 8037);
    expect(manifest.sha256ByFile['MoHai-x64-v1.1.0.exe'], expectedSha);

    final tempDir = await Directory.systemTemp.createTemp('seacloud_sha_test_');
    try {
      final staleFile = File('${tempDir.path}/MoHai-x64-v1.0.9.exe')..writeAsStringSync('old');
      final mockDio = Dio()..httpClientAdapter = _FakeStreamAdapter(bytes: payload);

      // 1) SHA-256 不匹配时阻断并清理 .part
      final badAsset = ReleaseAsset(
        name: 'MoHai-x64-v1.1.0.exe',
        downloadUrl: 'https://github.com/Mowen559/seacloud/releases/download/v1.1.0/MoHai-x64-v1.1.0.exe',
        sizeBytes: payload.length,
        platform: ReleasePlatform.windows,
        sha256: '0' * 64,
      );
      await expectLater(
        AppUpdateService.instance.downloadAsset(
          asset: badAsset,
          saveDirOverride: tempDir.path,
          customDio: mockDio,
          onProgress: (_) {},
        ),
        throwsA(predicate<Object>((e) => e.toString().contains('SHA-256'))),
      );
      expect(await staleFile.exists(), isFalse);
      expect(await File('${tempDir.path}/MoHai-x64-v1.1.0.exe.part').exists(), isFalse);

      // 2) SHA-256 匹配时正常落盘
      final okPath = await AppUpdateService.instance.downloadAsset(
        asset: badAsset.copyWith(sha256: expectedSha),
        saveDirOverride: tempDir.path,
        customDio: mockDio,
        onProgress: (_) {},
      );
      expect(await File(okPath).exists(), isTrue);
    } finally {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    }
  });

  testWidgets('UpdateDownloadProgressCard 在 TV 无直装权限提示时展示复制链接与目录按钮', (tester) async {
    var copied = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: UpdateDownloadProgressCard(
            isDownloading: false,
            progress: null,
            downloadedPath: '/tmp/MoHai-TV-universal.apk',
            downloadError: null,
            externalInstallNotice: 'TV 专用版已禁用应用内安装权限以兼容电视系统，请通过文件管理器安装',
            onCancel: () {},
            onOpenFile: () {},
            onRevealFolder: () {},
            onCopyLink: () => copied = true,
          ),
        ),
      ),
    );
    expect(find.textContaining('TV 专用版已禁用应用内安装权限'), findsOneWidget);
    expect(find.text('安装 / 打开'), findsNothing);
    await tester.tap(find.text('复制加速链接'));
    expect(copied, isTrue);
    expect(find.text('打开目录'), findsOneWidget);
  });

  test('parseExpandedAssetsHtml 从镜像网页资产片段解析全部 5 平台安装包', () {
    const sampleHtml = '''
      <a href="/Mowen559/InkFolio/releases/download/v1.0.7/seacloud-windows-x64-v1.0.7.zip">win</a>
      <span>35.4 MB</span>
      <a href="/Mowen559/InkFolio/releases/download/v1.0.7/seacloud-macos-arm64-v1.0.7.dmg">mac</a>
      <span>42.1 MB</span>
      <a href="/Mowen559/InkFolio/releases/download/v1.0.7/seacloud-ios-v1.0.7.ipa">ios</a>
      <span>38.0 MB</span>
      <a href="/Mowen559/InkFolio/releases/download/v1.0.7/seacloud-android-v1.0.7.apk">apk</a>
      <span>51.2 MB</span>
      <a href="/Mowen559/InkFolio/releases/download/v1.0.7/seacloud-harmony-v1.0.7.hap">hap</a>
      <span>29.6 MB</span>
    ''';

    final assets = AppUpdateService.parseExpandedAssetsHtml(sampleHtml, 'v1.0.7');
    expect(assets.length, 5);
    expect(assets.map((a) => a.platform).toSet(), {
      ReleasePlatform.windows,
      ReleasePlatform.macos,
      ReleasePlatform.ios,
      ReleasePlatform.android,
      ReleasePlatform.harmonyos,
    });
    expect(assets.first.sizeBytes, greaterThan(35 * 1024 * 1024));
  });

  test('AppUpdateService.downloadAsset 支持镜像流式下载、进度汇报与取消清理', () async {
    final payload = Uint8List.fromList([0x50, 0x4B, 0x03, 0x04, ...List<int>.generate(64 * 1024 - 4, (i) => i % 251)]);
    String? requestedUrl;
    final mockDio = Dio()
      ..httpClientAdapter = _FakeStreamAdapter(
        bytes: payload,
        onRequest: (uri) => requestedUrl = uri.toString(),
      );

    final tempDir = await Directory.systemTemp.createTemp('seacloud_upd_test_');
    try {
      const asset = ReleaseAsset(
        name: 'seacloud-windows-x64-v1.0.7.zip',
        downloadUrl: 'https://github.com/Mowen559/seacloud/releases/download/v1.0.7/seacloud-windows-x64-v1.0.7.zip',
        sizeBytes: 64 * 1024,
        platform: ReleasePlatform.windows,
      );
      final progressEvents = <DownloadProgress>[];
      final savedPath = await AppUpdateService.instance.downloadAsset(
        asset: asset,
        mirrorPrefix: 'https://ghfast.top/',
        saveDirOverride: tempDir.path,
        customDio: mockDio,
        onProgress: progressEvents.add,
      );

      expect(requestedUrl, 'https://ghfast.top/${asset.downloadUrl}');
      final savedFile = File(savedPath);
      expect(await savedFile.exists(), isTrue);
      expect(await savedFile.length(), payload.length);
      expect(progressEvents, isNotEmpty);
      expect(progressEvents.last.receivedBytes, payload.length);

      // 验证取消下载会自动清理 .part 临时文件
      final cancelToken = CancelToken();
      final slowDio = Dio()
        ..httpClientAdapter = _FakeStreamAdapter(
          bytes: payload,
          delayBetweenChunks: const Duration(milliseconds: 50),
        );
      Timer(const Duration(milliseconds: 10), () => cancelToken.cancel('test_cancel'));
      await expectLater(
        AppUpdateService.instance.downloadAsset(
          asset: asset,
          mirrorPrefix: 'https://ghfast.top/',
          saveDirOverride: tempDir.path,
          cancelToken: cancelToken,
          customDio: slowDio,
          onProgress: (_) {},
        ),
        throwsA(isA<DioException>()),
      );
      expect(await File('$savedPath.part').exists(), isFalse);
    } finally {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    }
  });

  testWidgets('设置页展示更新入口且 AppUpdateDialog 完整渲染多平台安装列表', (tester) async {
    AppSettings.debugVarWriterOverride = (_, __) async {};
    await AppSettings.instance.acceptUserAgreement();

    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(size: Size(1280, 900)),
          child: SyncPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final updateTile = find.text('检查更新与加速下载');
    await tester.scrollUntilVisible(updateTile, 200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(updateTile, findsOneWidget);

    const sampleRelease = AppReleaseInfo(
      tagName: 'v1.0.9',
      version: '1.0.9',
      title: 'SeaCloud v1.0.9',
      releaseNotes: '新增多平台镜像加速下载支持',
      publishedAt: '2026-11-29',
      htmlUrl: 'https://github.com/Mowen559/seacloud/releases/tag/v1.0.9',
      assets: [
        ReleaseAsset(
          name: 'seacloud-windows-x64-v1.0.9.zip',
          downloadUrl: 'https://github.com/Mowen559/seacloud/releases/download/v1.0.9/seacloud-windows-x64-v1.0.9.zip',
          sizeBytes: 36000000,
          platform: ReleasePlatform.windows,
        ),
        ReleaseAsset(
          name: 'seacloud-macos-arm64-v1.0.9.dmg',
          downloadUrl: 'https://github.com/Mowen559/seacloud/releases/download/v1.0.9/seacloud-macos-arm64-v1.0.9.dmg',
          sizeBytes: 41000000,
          platform: ReleasePlatform.macos,
        ),
        ReleaseAsset(
          name: 'seacloud-ios-v1.0.9.ipa',
          downloadUrl: 'https://github.com/Mowen559/seacloud/releases/download/v1.0.9/seacloud-ios-v1.0.9.ipa',
          sizeBytes: 38000000,
          platform: ReleasePlatform.ios,
        ),
        ReleaseAsset(
          name: 'seacloud-android-v1.0.9.apk',
          downloadUrl: 'https://github.com/Mowen559/seacloud/releases/download/v1.0.9/seacloud-android-v1.0.9.apk',
          sizeBytes: 51000000,
          platform: ReleasePlatform.android,
        ),
        ReleaseAsset(
          name: 'seacloud-harmony-v1.0.9.hap',
          downloadUrl: 'https://github.com/Mowen559/seacloud/releases/download/v1.0.9/seacloud-harmony-v1.0.9.hap',
          sizeBytes: 29000000,
          platform: ReleasePlatform.harmonyos,
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppUpdateDialog(
            initialResult: UpdateCheckResult(
              release: sampleRelease,
              currentVersion: 'v1.0.6+12',
              hasUpdate: true,
              currentPlatform: ReleasePlatform.windows,
              recommendedAsset: sampleRelease.assets.first,
              sourceChannel: 'GHFast 极速镜像',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('发现新版本 v1.0.9'), findsOneWidget);
    final allAssetsToggle = find.text('全平台安装包 (5)');
    expect(allAssetsToggle, findsOneWidget);
    await tester.tap(allAssetsToggle);
    await tester.pumpAndSettle();
    expect(find.text('Windows'), findsOneWidget);
    expect(find.text('macOS'), findsOneWidget);
    expect(find.text('iOS'), findsOneWidget);
    expect(find.text('Android'), findsOneWidget);
    expect(find.text('HarmonyOS'), findsOneWidget);

    await tester.pump(const Duration(seconds: 11));
  });

  test('AppUpdateService 与 ReleaseMirror 指向 InkFolio 并附带防缓存请求头', () async {
    expect(AppUpdateService.repoOwner, 'Mowen559');
    expect(AppUpdateService.repoName, 'InkFolio');

    RequestOptions? captured;
    final mockDio = Dio()
      ..httpClientAdapter = _FakeHeadAdapter((opts) {
        captured = opts;
      });
    final res = await ReleaseMirror.probeMirror(
      mockDio,
      ReleaseMirror.presets.firstWhere((p) => p.id == 'direct'),
    );
    expect(res.ok, isTrue);
    expect(captured?.uri.toString(), 'https://github.com/Mowen559/InkFolio/releases/latest');
    expect(captured?.headers['Cache-Control'], 'no-cache, no-store');
    expect(captured?.headers['Pragma'], 'no-cache');
  });

  test('downloadAsset 首选镜像失败时自动切换可用节点，且默认镜像为 ghproxy.net', () async {
    expect(ReleaseMirror.defaultMirrorPrefix, 'https://ghproxy.net/');
    final payload = Uint8List.fromList([0x4D, 0x5A, ...List<int>.generate(4 * 1024 - 2, (i) => i % 251)]);
    final attempted = <String>[];
    final mockDio = Dio()
      ..httpClientAdapter = _FailFirstAdapter(
        bytes: payload,
        onAttempt: attempted.add,
        failPrefix: 'https://ghfast.top/',
      );
    final tempDir = await Directory.systemTemp.createTemp('inkfolio_failover_test_');
    try {
      const asset = ReleaseAsset(
        name: 'MoHai-x64-v1.1.1+8040.exe',
        downloadUrl: 'https://github.com/Mowen559/InkFolio/releases/download/v1.1.1%2B8040/MoHai-x64-v1.1.1+8040.exe',
        sizeBytes: 4 * 1024,
        platform: ReleasePlatform.windows,
      );
      final saved = await AppUpdateService.instance.downloadAsset(
        asset: asset,
        mirrorPrefix: 'https://ghfast.top/',
        saveDirOverride: tempDir.path,
        customDio: mockDio,
        onProgress: (_) {},
      );
      expect(await File(saved).exists(), isTrue);
      expect(attempted.length, 2);
      expect(attempted.first, startsWith('https://ghfast.top/'));
      expect(attempted.last, startsWith('https://ghproxy.net/'));
    } finally {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    }
  });

  test('AppUpdateDialog.cleanNotes 正确剥离加粗标记且不输出字面量 \$1', () {
    expect(
      AppUpdateDialog.cleanNotes('## 墨海云笈\n- **应用安装名**：墨海云笈'),
      '墨海云笈\n- 应用安装名：墨海云笈',
    );
  });

  test('downloadAsset 拦截 3KB 伪造 HTML 页面并自动换线拉取真实 APK（且移除 ghps.cc）', () async {
    expect(ReleaseMirror.presets.any((p) => p.prefix.contains('ghps.cc')), isFalse);
    final realApk = Uint8List.fromList([0x50, 0x4B, 0x03, 0x04, ...List<int>.filled(8192, 7)]);
    final fakeHtml = Uint8List.fromList('<!DOCTYPE html><html><title>天空</title></html>'.codeUnits);
    final attempted = <String>[];
    final mockDio = Dio()
      ..httpClientAdapter = _HtmlThenApkAdapter(
        fakeHtml: fakeHtml,
        realApk: realApk,
        onAttempt: attempted.add,
      );
    final tempDir = await Directory.systemTemp.createTemp('inkfolio_html_guard_test_');
    try {
      final asset = ReleaseAsset(
        name: 'MoHai-arm64-v8a-v1.1.1+8040.apk',
        downloadUrl: 'https://github.com/Mowen559/InkFolio/releases/download/v1.1.1%2B8040/MoHai-arm64-v8a-v1.1.1+8040.apk',
        sizeBytes: realApk.length,
        platform: ReleasePlatform.android,
      );
      final saved = await AppUpdateService.instance.downloadAsset(
        asset: asset,
        mirrorPrefix: 'https://ghproxy.net/',
        saveDirOverride: tempDir.path,
        customDio: mockDio,
        onProgress: (_) {},
      );
      expect(await File(saved).length(), realApk.length);
      expect(attempted.length, 2);
      expect(attempted.first, startsWith('https://ghproxy.net/'));
      expect(attempted.last, startsWith('https://github.com/'));
    } finally {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    }
  });
}

class _HtmlThenApkAdapter implements HttpClientAdapter {
  final Uint8List fakeHtml;
  final Uint8List realApk;
  final void Function(String url) onAttempt;
  _HtmlThenApkAdapter({required this.fakeHtml, required this.realApk, required this.onAttempt});

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final url = options.uri.toString();
    onAttempt(url);
    final isFirst = url.startsWith('https://ghproxy.net/');
    if (isFirst) {
      return ResponseBody(
        Stream<Uint8List>.value(fakeHtml),
        200,
        headers: {
          Headers.contentTypeHeader: ['text/html; charset=utf-8'],
          Headers.contentLengthHeader: ['${fakeHtml.length}'],
        },
      );
    }
    return ResponseBody(
      Stream<Uint8List>.value(realApk),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/vnd.android.package-archive'],
        Headers.contentLengthHeader: ['${realApk.length}'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _FailFirstAdapter implements HttpClientAdapter {
  final Uint8List bytes;
  final void Function(String url) onAttempt;
  final String failPrefix;
  _FailFirstAdapter({required this.bytes, required this.onAttempt, required this.failPrefix});

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final url = options.uri.toString();
    onAttempt(url);
    if (url.startsWith(failPrefix)) {
      throw DioException(requestOptions: options, type: DioExceptionType.connectionError, message: 'TLS failed');
    }
    return ResponseBody(
      Stream<Uint8List>.value(bytes),
      200,
      headers: {Headers.contentLengthHeader: ['${bytes.length}']},
    );
  }

  @override
  void close({bool force = false}) {}
}

class _FakeHeadAdapter implements HttpClientAdapter {
  final void Function(RequestOptions options) onRequest;
  _FakeHeadAdapter(this.onRequest);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    onRequest(options);
    return ResponseBody.fromString('', 200);
  }

  @override
  void close({bool force = false}) {}
}

class _FakeStreamAdapter implements HttpClientAdapter {
  final Uint8List bytes;
  final void Function(Uri uri)? onRequest;
  final Duration delayBetweenChunks;

  _FakeStreamAdapter({
    required this.bytes,
    this.onRequest,
    this.delayBetweenChunks = Duration.zero,
  });

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    onRequest?.call(options.uri);
    Stream<Uint8List> stream() async* {
      const chunkSize = 16 * 1024;
      for (var i = 0; i < bytes.length; i += chunkSize) {
        final end = (i + chunkSize).clamp(0, bytes.length);
        if (delayBetweenChunks > Duration.zero) {
          await Future<void>.delayed(delayBetweenChunks);
        }
        yield Uint8List.sublistView(bytes, i, end);
      }
    }

    return ResponseBody(
      stream(),
      200,
      headers: {
        Headers.contentLengthHeader: ['${bytes.length}'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
