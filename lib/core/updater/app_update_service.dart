import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../config/app_directory_resolver.dart';
import '../config/app_settings.dart';
import '../device/app_device_info_service.dart';
import '../device/tv_edition_profile.dart';
import 'release_checksums.dart';
import 'release_html_parser.dart';
import 'release_mirror.dart';
import 'release_models.dart';

/// 版本检查聚合结果
class UpdateCheckResult {
  final AppReleaseInfo release;
  final String currentVersion;
  final bool hasUpdate;
  final ReleasePlatform currentPlatform;
  final ReleaseAsset? recommendedAsset;
  final String sourceChannel;

  const UpdateCheckResult({
    required this.release,
    required this.currentVersion,
    required this.hasUpdate,
    required this.currentPlatform,
    required this.recommendedAsset,
    required this.sourceChannel,
  });
}

/// 安装或打开文件结果状态
enum InstallActionStatus {
  started,
  permissionRequired,
  externalInstallRequired,
  revealedInFolder,
  unsupported,
  error,
}

class InstallActionResult {
  final InstallActionStatus status;
  final String message;

  const InstallActionResult(this.status, this.message);
}

/// 应用内更新检查与 GitHub 镜像加速流式下载服务（Mowen559/InkFolio）
class AppUpdateService {
  static final AppUpdateService instance = AppUpdateService._internal();
  factory AppUpdateService() => instance;
  AppUpdateService._internal();

  static const String repoOwner = 'Mowen559';
  static const String repoName = 'InkFolio';
  static const MethodChannel _updaterChannel = MethodChannel('deepcloud/updater');

  late final Dio _dio = _createDio();
  Dio get dio => _dio;

  static Dio _createDio() {
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 30),
      headers: const {'User-Agent': 'SeaCloud-Client-Updater'},
    ));
    if (!kIsWeb) {
      dio.httpClientAdapter = IOHttpClientAdapter(
        createHttpClient: () {
          final client = HttpClient();
          client.findProxy = HttpClient.findProxyFromEnvironment;
          return client;
        },
      );
    }
    return dio;
  }

  /// 检测 GitHub 最新发版（优先 GitHub API，失败时自动走镜像网页回退解析）
  Future<UpdateCheckResult> checkLatestRelease({
    String? preferredMirror,
    Dio? customDio,
    bool? isTvOverride,
  }) async {
    final client = customDio ?? _dio;
    final devInfo = await AppDeviceInfoService.instance.getDeviceInfo();
    final localVer = devInfo.clientVersion;
    final platform = AppReleaseInfo.detectCurrentPlatform();
    final mirror = preferredMirror ?? AppSettings.instance.updateMirrorPrefix;
    final isTv = isTvOverride ?? TvEditionProfile.isTvRuntime;

    final fetched = await _resolveRelease(client, mirror);
    final release = await _enrichWithChecksums(client, fetched.$1, mirror);
    final hasUpdate = SemverComparator.compare(
          release.version,
          localVer,
          remoteBuildNumber: release.buildNumber,
        ) >
        0;
    final recommended = release.selectBestAsset(
      platform,
      preferredArch: devInfo.architecture,
      isTv: isTv,
    );
    return UpdateCheckResult(
      release: release,
      currentVersion: localVer,
      hasUpdate: hasUpdate,
      currentPlatform: platform,
      recommendedAsset: recommended,
      sourceChannel: fetched.$2,
    );
  }

  Future<(AppReleaseInfo, String)> _resolveRelease(Dio client, String mirror) async {
    AppReleaseInfo? release;
    String channel = 'GitHub API';
    try {
      release = await _fetchFromGitHubApi(client);
    } catch (_) {
      release = null;
    }
    if (release == null || release.assets.isEmpty) {
      for (final prefix in ReleaseMirror.candidatePrefixes(mirror)) {
        try {
          final fetched = await _fetchViaMirrorHtml(client, prefix);
          if (fetched != null) {
            release = fetched;
            channel = ReleaseMirror.describePrefix(prefix);
            break;
          }
        } catch (_) {}
      }
    }
    if (release == null) {
      throw Exception('无法获取 $repoOwner/$repoName 最新发版信息，请检查网络或切换镜像节点');
    }
    return (release, channel);
  }

  static String _appendCacheBuster(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) return url;
    final params = Map<String, String>.from(uri.queryParameters);
    params['_ts'] = DateTime.now().millisecondsSinceEpoch.toString();
    return uri.replace(queryParameters: params).toString();
  }

  Future<AppReleaseInfo> _enrichWithChecksums(
    Dio client,
    AppReleaseInfo release,
    String mirror,
  ) async {
    final checksumAsset = release.checksumsAsset;
    if (checksumAsset == null) return release;
    try {
      final url = _appendCacheBuster(ReleaseMirror.applyMirror(checksumAsset.downloadUrl, mirror));
      final res = await client.get<String>(
        url,
        options: Options(
          responseType: ResponseType.plain,
          sendTimeout: const Duration(seconds: 6),
          receiveTimeout: const Duration(seconds: 8),
          headers: const {
            'Cache-Control': 'no-cache, no-store',
            'Pragma': 'no-cache',
          },
        ),
      );
      final manifest = ReleaseChecksumsManifest.parse(res.data ?? '');
      final updatedAssets = release.assets
          .map((a) => a.copyWith(sha256: manifest.sha256ByFile[a.name]))
          .toList(growable: false);
      return release.copyWith(
        assets: updatedAssets,
        buildNumber: manifest.buildNumber,
      );
    } catch (_) {
      return release;
    }
  }

  Future<AppReleaseInfo?> _fetchFromGitHubApi(Dio client) async {
    const apiUrl = 'https://api.github.com/repos/$repoOwner/$repoName/releases/latest';
    final res = await client.get<Map<String, dynamic>>(
      apiUrl,
      options: Options(
        sendTimeout: const Duration(seconds: 7),
        receiveTimeout: const Duration(seconds: 8),
        headers: const {
          'Accept': 'application/vnd.github+json',
          'Cache-Control': 'no-cache, no-store',
          'Pragma': 'no-cache',
        },
      ),
    );
    final data = res.data;
    if (data == null || data['tag_name'] == null) return null;
    final rawAssets = (data['assets'] as List?) ?? const [];
    final allAssets = rawAssets
        .whereType<Map>()
        .map((m) => ReleaseAsset.fromGitHubJson(Map<String, dynamic>.from(m)))
        .where((a) => a.downloadUrl.isNotEmpty)
        .toList();
    final partitioned = _partitionChecksumsAsset(allAssets);
    final tag = data['tag_name'].toString();
    return AppReleaseInfo(
      tagName: tag,
      version: tag.replaceFirst(RegExp(r'^v', caseSensitive: false), ''),
      title: (data['name'] ?? tag).toString(),
      releaseNotes: (data['body'] ?? '').toString().trim(),
      publishedAt: (data['published_at'] ?? '').toString(),
      htmlUrl: (data['html_url'] ?? 'https://github.com/$repoOwner/$repoName/releases/tag/$tag').toString(),
      assets: partitioned.$1,
      checksumsAsset: partitioned.$2,
    );
  }

  Future<AppReleaseInfo?> _fetchViaMirrorHtml(Dio client, String mirrorPrefix) async {
    final latestUrl = _appendCacheBuster(
      ReleaseMirror.applyMirror(
        'https://github.com/$repoOwner/$repoName/releases/latest',
        mirrorPrefix,
      ),
    );
    final latestRes = await client.get<String>(
      latestUrl,
      options: Options(
        responseType: ResponseType.plain,
        sendTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 10),
        followRedirects: true,
        headers: const {
          'Cache-Control': 'no-cache, no-store',
          'Pragma': 'no-cache',
        },
      ),
    );
    final tag = extractTagFromReleaseResponse(latestRes.realUri.toString(), latestRes.data ?? '');
    if (tag == null || tag.isEmpty) return null;

    final assetsUrl = _appendCacheBuster(
      ReleaseMirror.applyMirror(
        'https://github.com/$repoOwner/$repoName/releases/expanded_assets/$tag',
        mirrorPrefix,
      ),
    );
    final assetsRes = await client.get<String>(
      assetsUrl,
      options: Options(
        responseType: ResponseType.plain,
        sendTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 10),
        headers: const {
          'Cache-Control': 'no-cache, no-store',
          'Pragma': 'no-cache',
        },
      ),
    );
    final partitioned = _partitionChecksumsAsset(parseExpandedAssetsHtml(assetsRes.data ?? '', tag));
    return AppReleaseInfo(
      tagName: tag,
      version: tag.replaceFirst(RegExp(r'^v', caseSensitive: false), ''),
      title: 'Release $tag',
      releaseNotes: '',
      publishedAt: '',
      htmlUrl: 'https://github.com/$repoOwner/$repoName/releases/tag/$tag',
      assets: partitioned.$1,
      checksumsAsset: partitioned.$2,
    );
  }

  static (List<ReleaseAsset>, ReleaseAsset?) _partitionChecksumsAsset(List<ReleaseAsset> all) {
    ReleaseAsset? checksums;
    final installables = <ReleaseAsset>[];
    for (final item in all) {
      if (item.name.toLowerCase() == 'checksums.txt') {
        checksums = item;
      } else {
        installables.add(item);
      }
    }
    return (installables, checksums);
  }

  @visibleForTesting
  static String? extractTagFromReleaseResponse(String finalUri, String html) =>
      ReleaseHtmlParser.extractTagFromReleaseResponse(finalUri, html, repoOwner: repoOwner, repoName: repoName);

  @visibleForTesting
  static List<ReleaseAsset> parseExpandedAssetsHtml(String html, String tag) =>
      ReleaseHtmlParser.parseExpandedAssetsHtml(html, tag, repoOwner: repoOwner, repoName: repoName);

  /// 解析默认更新缓存目录
  Future<Directory> resolveUpdateDirectory({String? saveDirOverride}) async {
    if (saveDirOverride != null && saveDirOverride.isNotEmpty) {
      final dir = Directory(saveDirOverride);
      if (!await dir.exists()) await dir.create(recursive: true);
      return dir;
    }
    Directory baseDir;
    try {
      baseDir = AppDirectoryResolver.isPortableWindowsDataActive()
          ? await AppDirectoryResolver.resolveSupportDirectory()
          : ((await getDownloadsDirectory()) ?? await AppDirectoryResolver.resolveSupportDirectory());
    } catch (_) {
      baseDir = await AppDirectoryResolver.resolveCacheDirectory();
    }
    final updateDir = Directory(p.join(baseDir.path, 'SeaCloudUpdates'));
    if (!await updateDir.exists()) await updateDir.create(recursive: true);
    return updateDir;
  }

  /// 解析本次更新包本地保存路径
  Future<String> resolveTargetFilePath(String fileName, {String? saveDirOverride}) async {
    final dir = await resolveUpdateDirectory(saveDirOverride: saveDirOverride);
    return p.join(dir.path, fileName);
  }

  /// 应用更新后启动时清理更新目录残留安装包
  Future<int> cleanupStaleCache({String? saveDirOverride, String? keepFileName}) async {
    try {
      final dir = await resolveUpdateDirectory(saveDirOverride: saveDirOverride);
      return ReleaseChecksums.cleanupStaleUpdates(dir, keepFileName: keepFileName);
    } catch (_) {
      return 0;
    }
  }

  /// 借助当前加速镜像流式下载指定平台安装包并校验 SHA-256（失败自动切换备用镜像/直连）
  Future<String> downloadAsset({
    required ReleaseAsset asset,
    String? mirrorPrefix,
    required void Function(DownloadProgress progress) onProgress,
    CancelToken? cancelToken,
    String? saveDirOverride,
    Dio? customDio,
  }) async {
    final client = customDio ?? _dio;
    final effectiveMirror = mirrorPrefix ?? AppSettings.instance.updateMirrorPrefix;
    final targetPath = await resolveTargetFilePath(asset.name, saveDirOverride: saveDirOverride);
    final partFile = File('$targetPath.part');
    await ReleaseChecksums.cleanupStaleUpdates(Directory(p.dirname(targetPath)), keepFileName: asset.name);
    Object? lastError;
    for (final prefix in ReleaseMirror.downloadCandidatePrefixes(effectiveMirror)) {
      final targetUrl = ReleaseMirror.applyMirror(asset.downloadUrl, prefix);
      if (await partFile.exists()) await partFile.delete();
      final sw = Stopwatch()..start();
      var lastReportMs = 0;
      try {
        final res = await client.download(
          targetUrl,
          partFile.path,
          cancelToken: cancelToken,
          deleteOnError: true,
          options: Options(receiveTimeout: const Duration(minutes: 10), followRedirects: true),
          onReceiveProgress: (received, total) {
            final nowMs = sw.elapsedMilliseconds;
            if (nowMs - lastReportMs >= 120 || (total > 0 && received >= total)) {
              lastReportMs = nowMs;
              onProgress(DownloadProgress(
                receivedBytes: received,
                totalBytes: total > 0 ? total : asset.sizeBytes,
                bytesPerSecond: nowMs > 0 ? received / (nowMs / 1000.0) : 0.0,
              ));
            }
          },
        );
        await ReleaseChecksums.validateInstallerFile(
          partFile,
          fileName: asset.name,
          expectedSizeBytes: asset.sizeBytes,
          expectedSha256: asset.sha256,
          contentType: res.headers.value(Headers.contentTypeHeader),
        );
        final targetFile = File(targetPath);
        if (await targetFile.exists()) await targetFile.delete();
        await partFile.rename(targetPath);
        return targetPath;
      } catch (e) {
        if (await partFile.exists()) {
          try {
            await partFile.delete();
          } catch (_) {}
        }
        if ((e is DioException && e.type == DioExceptionType.cancel) || (cancelToken?.isCancelled ?? false)) {
          rethrow;
        }
        lastError = e;
      }
    }
    throw lastError ?? Exception('下载失败，所有镜像节点均不可用');
  }

  /// 下载完成后按运行平台执行安装或定位文件
  Future<InstallActionResult> installOrOpenFile(
    String filePath, {
    @visibleForTesting Future<void> Function()? onWindowsExit,
  }) async {
    final lower = filePath.toLowerCase();
    if (Platform.isAndroid && lower.endsWith('.apk')) {
      return _installAndroidApk(filePath);
    }
    if (Platform.isWindows) {
      if (lower.endsWith('.exe') || lower.endsWith('.msix') || lower.endsWith('.msi')) {
        final args = lower.endsWith('.exe') ? const ['/CLOSEAPPLICATIONS', '/RESTARTAPPLICATIONS'] : const <String>[];
        await Process.start(filePath, args, mode: ProcessStartMode.detached);
        unawaited((onWindowsExit ?? _defaultExitWindowsApp)());
        return const InstallActionResult(InstallActionStatus.started, '已启动 Windows 安装程序，正在退出应用以完成覆盖安装');
      }
      await revealInFolder(filePath);
      return const InstallActionResult(InstallActionStatus.revealedInFolder, '已在文件管理器中定位安装包');
    }
    if (Platform.isMacOS) {
      await Process.run('open', [filePath]);
      return const InstallActionResult(InstallActionStatus.started, '已打开 macOS 安装包');
    }
    final opened = await launchUrl(Uri.file(filePath), mode: LaunchMode.externalApplication);
    return opened
        ? const InstallActionResult(InstallActionStatus.started, '已打开安装包')
        : const InstallActionResult(InstallActionStatus.unsupported, '当前系统暂不支持直装，请手动打开下载文件');
  }

  static Future<void> _defaultExitWindowsApp() async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    exit(0);
  }

  Future<InstallActionResult> _installAndroidApk(String filePath) async {
    try {
      final res = await _updaterChannel.invokeMethod<String>('installApk', {'filePath': filePath});
      return switch (res) {
        'no_install_permission_declared' => const InstallActionResult(
            InstallActionStatus.externalInstallRequired,
            'TV 专用版已禁用应用内安装权限以兼容电视系统，请点击「打开目录」或复制链接通过文件管理器/U 盘安装',
          ),
        'permission_required' => const InstallActionResult(
            InstallActionStatus.permissionRequired,
            '请在系统设置中允许安装未知来源应用后，再次点击安装',
          ),
        'started' => const InstallActionResult(InstallActionStatus.started, '正在唤起 Android 系统安装器'),
        _ => InstallActionResult(InstallActionStatus.error, '调起安装器失败: $res'),
      };
    } catch (e) {
      return InstallActionResult(InstallActionStatus.error, '调起安装器异常: $e');
    }
  }

  /// 在桌面或文件管理器中选中/打开已下载文件所在目录（返回是否成功唤起）
  Future<bool> revealInFolder(String filePath) async {
    try {
      if (Platform.isWindows) {
        await Process.run('explorer.exe', ['/select,$filePath']);
        return true;
      }
      if (Platform.isMacOS) {
        await Process.run('open', ['-R', filePath]);
        return true;
      }
      if (Platform.isAndroid) {
        final res = await _updaterChannel.invokeMethod<String>('openContainingFolder', {'filePath': filePath});
        return res == 'opened';
      }
      return await launchUrl(Uri.file(p.dirname(filePath)), mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }

  /// 使用浏览器打开加速下载直链
  Future<bool> openInBrowser(String rawUrl, {String? mirrorPrefix}) async {
    final effective = mirrorPrefix ?? AppSettings.instance.updateMirrorPrefix;
    final accelerated = ReleaseMirror.applyMirror(rawUrl, effective);
    final uri = Uri.tryParse(accelerated);
    if (uri == null) return false;
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}
