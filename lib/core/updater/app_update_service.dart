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
enum InstallActionStatus { started, permissionRequired, revealedInFolder, unsupported, error }

class InstallActionResult {
  final InstallActionStatus status;
  final String message;

  const InstallActionResult(this.status, this.message);
}

/// 应用内更新检查与 GitHub 镜像加速流式下载服务（Mowen559/seacloud）
class AppUpdateService {
  static final AppUpdateService instance = AppUpdateService._internal();
  factory AppUpdateService() => instance;
  AppUpdateService._internal();

  static const String repoOwner = 'Mowen559';
  static const String repoName = 'seacloud';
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
          client.badCertificateCallback = (_, __, ___) => true;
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
  }) async {
    final client = customDio ?? _dio;
    final devInfo = await AppDeviceInfoService.instance.getDeviceInfo();
    final localVer = devInfo.clientVersion;
    final platform = AppReleaseInfo.detectCurrentPlatform();
    final mirror = preferredMirror ?? AppSettings.instance.updateMirrorPrefix;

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

    final hasUpdate = SemverComparator.compare(release.version, localVer) > 0;
    final recommended = release.selectBestAsset(platform, preferredArch: devInfo.architecture);
    return UpdateCheckResult(
      release: release,
      currentVersion: localVer,
      hasUpdate: hasUpdate,
      currentPlatform: platform,
      recommendedAsset: recommended,
      sourceChannel: channel,
    );
  }

  Future<AppReleaseInfo?> _fetchFromGitHubApi(Dio client) async {
    const apiUrl = 'https://api.github.com/repos/$repoOwner/$repoName/releases/latest';
    final res = await client.get<Map<String, dynamic>>(
      apiUrl,
      options: Options(
        sendTimeout: const Duration(seconds: 7),
        receiveTimeout: const Duration(seconds: 8),
        headers: const {'Accept': 'application/vnd.github+json'},
      ),
    );
    final data = res.data;
    if (data == null || data['tag_name'] == null) return null;
    final rawAssets = (data['assets'] as List?) ?? const [];
    final assets = rawAssets
        .whereType<Map>()
        .map((m) => ReleaseAsset.fromGitHubJson(Map<String, dynamic>.from(m)))
        .where((a) => a.downloadUrl.isNotEmpty)
        .toList();
    final tag = data['tag_name'].toString();
    return AppReleaseInfo(
      tagName: tag,
      version: tag.replaceFirst(RegExp(r'^v', caseSensitive: false), ''),
      title: (data['name'] ?? tag).toString(),
      releaseNotes: (data['body'] ?? '').toString().trim(),
      publishedAt: (data['published_at'] ?? '').toString(),
      htmlUrl: (data['html_url'] ?? 'https://github.com/$repoOwner/$repoName/releases/tag/$tag').toString(),
      assets: assets,
    );
  }

  Future<AppReleaseInfo?> _fetchViaMirrorHtml(Dio client, String mirrorPrefix) async {
    final latestUrl = ReleaseMirror.applyMirror(
      'https://github.com/$repoOwner/$repoName/releases/latest',
      mirrorPrefix,
    );
    final latestRes = await client.get<String>(
      latestUrl,
      options: Options(
        responseType: ResponseType.plain,
        sendTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 10),
        followRedirects: true,
      ),
    );
    final tag = extractTagFromReleaseResponse(latestRes.realUri.toString(), latestRes.data ?? '');
    if (tag == null || tag.isEmpty) return null;

    final assetsUrl = ReleaseMirror.applyMirror(
      'https://github.com/$repoOwner/$repoName/releases/expanded_assets/$tag',
      mirrorPrefix,
    );
    final assetsRes = await client.get<String>(
      assetsUrl,
      options: Options(
        responseType: ResponseType.plain,
        sendTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 10),
      ),
    );
    final assets = parseExpandedAssetsHtml(assetsRes.data ?? '', tag);
    return AppReleaseInfo(
      tagName: tag,
      version: tag.replaceFirst(RegExp(r'^v', caseSensitive: false), ''),
      title: 'Release $tag',
      releaseNotes: '',
      publishedAt: '',
      htmlUrl: 'https://github.com/$repoOwner/$repoName/releases/tag/$tag',
      assets: assets,
    );
  }

  /// 从 releases/latest 跳转 URL 或 HTML 中提取 tag_name
  @visibleForTesting
  static String? extractTagFromReleaseResponse(String finalUri, String html) {
    final uriMatch = RegExp(r'/releases/tag/([^/?#]+)').firstMatch(finalUri);
    if (uriMatch != null) return Uri.decodeComponent(uriMatch.group(1)!);
    final htmlMatch = RegExp('/$repoOwner/$repoName/releases/tag/([^"\'<>/?#]+)').firstMatch(html);
    if (htmlMatch != null) return Uri.decodeComponent(htmlMatch.group(1)!);
    return null;
  }

  /// 解析 GitHub `expanded_assets` HTML 片段提取多平台安装资产
  @visibleForTesting
  static List<ReleaseAsset> parseExpandedAssetsHtml(String html, String tag) {
    final linkPattern = RegExp(
      'href="(/$repoOwner/$repoName/releases/download/[^"]+)"',
      caseSensitive: false,
    );
    final seen = <String>{};
    final out = <ReleaseAsset>[];
    for (final m in linkPattern.allMatches(html)) {
      final path = m.group(1)!;
      final fileName = Uri.decodeComponent(path.split('/').last);
      if (fileName.isEmpty || !seen.add(fileName)) continue;
      final fullUrl = 'https://github.com$path';
      out.add(ReleaseAsset(
        name: fileName,
        downloadUrl: fullUrl,
        sizeBytes: _extractNearbySize(html, m.end),
        platform: ReleaseAsset.classifyPlatform(fileName),
        archHint: ReleaseAsset.extractArchHint(fileName),
      ));
    }
    return out;
  }

  static int _extractNearbySize(String html, int fromIndex) {
    final end = (fromIndex + 500).clamp(0, html.length);
    final slice = html.substring(fromIndex, end);
    final m = RegExp(r'(\d+(?:\.\d+)?)\s*(GB|MB|KB|B)\b', caseSensitive: false).firstMatch(slice);
    if (m == null) return 0;
    final val = double.tryParse(m.group(1)!) ?? 0;
    return switch (m.group(2)!.toUpperCase()) {
      'GB' => (val * 1024 * 1024 * 1024).round(),
      'MB' => (val * 1024 * 1024).round(),
      'KB' => (val * 1024).round(),
      _ => val.round(),
    };
  }

  /// 解析本次更新包本地保存路径
  Future<String> resolveTargetFilePath(String fileName, {String? saveDirOverride}) async {
    if (saveDirOverride != null && saveDirOverride.isNotEmpty) {
      await Directory(saveDirOverride).create(recursive: true);
      return p.join(saveDirOverride, fileName);
    }
    Directory baseDir;
    try {
      if (AppDirectoryResolver.isPortableWindowsDataActive()) {
        baseDir = await AppDirectoryResolver.resolveSupportDirectory();
      } else {
        baseDir = (await getDownloadsDirectory()) ?? await AppDirectoryResolver.resolveSupportDirectory();
      }
    } catch (_) {
      baseDir = await AppDirectoryResolver.resolveCacheDirectory();
    }
    final updateDir = Directory(p.join(baseDir.path, 'SeaCloudUpdates'));
    if (!await updateDir.exists()) {
      await updateDir.create(recursive: true);
    }
    return p.join(updateDir.path, fileName);
  }

  /// 借助当前加速镜像流式下载指定平台安装包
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
    final targetUrl = ReleaseMirror.applyMirror(asset.downloadUrl, effectiveMirror);
    final targetPath = await resolveTargetFilePath(asset.name, saveDirOverride: saveDirOverride);
    final partPath = '$targetPath.part';

    final partFile = File(partPath);
    if (await partFile.exists()) await partFile.delete();

    final sw = Stopwatch()..start();
    var lastReportMs = 0;

    try {
      await client.download(
        targetUrl,
        partPath,
        cancelToken: cancelToken,
        deleteOnError: true,
        options: Options(
          receiveTimeout: const Duration(minutes: 10),
          followRedirects: true,
        ),
        onReceiveProgress: (received, total) {
          final nowMs = sw.elapsedMilliseconds;
          if (nowMs - lastReportMs >= 120 || (total > 0 && received >= total)) {
            lastReportMs = nowMs;
            final sec = nowMs / 1000.0;
            final speed = sec > 0 ? received / sec : 0.0;
            onProgress(DownloadProgress(
              receivedBytes: received,
              totalBytes: total > 0 ? total : asset.sizeBytes,
              bytesPerSecond: speed,
            ));
          }
        },
      );
      final targetFile = File(targetPath);
      if (await targetFile.exists()) await targetFile.delete();
      await File(partPath).rename(targetPath);
      return targetPath;
    } catch (e) {
      if (await partFile.exists()) {
        try {
          await partFile.delete();
        } catch (_) {}
      }
      rethrow;
    }
  }

  /// 下载完成后按运行平台执行安装或定位文件
  Future<InstallActionResult> installOrOpenFile(String filePath) async {
    final lower = filePath.toLowerCase();
    if (Platform.isAndroid && lower.endsWith('.apk')) {
      return _installAndroidApk(filePath);
    }
    if (Platform.isWindows) {
      if (lower.endsWith('.exe') || lower.endsWith('.msix') || lower.endsWith('.msi')) {
        await Process.start(filePath, const [], mode: ProcessStartMode.detached);
        return const InstallActionResult(InstallActionStatus.started, '已启动 Windows 安装程序');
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

  Future<InstallActionResult> _installAndroidApk(String filePath) async {
    try {
      final res = await _updaterChannel.invokeMethod<String>('installApk', {'filePath': filePath});
      if (res == 'permission_required') {
        return const InstallActionResult(
          InstallActionStatus.permissionRequired,
          '请在系统设置中允许安装未知来源应用后，再次点击安装',
        );
      }
      if (res == 'started') {
        return const InstallActionResult(InstallActionStatus.started, '正在唤起 Android 系统安装器');
      }
      return InstallActionResult(InstallActionStatus.error, '调起安装器失败: $res');
    } catch (e) {
      return InstallActionResult(InstallActionStatus.error, '调起安装器异常: $e');
    }
  }

  /// 在桌面文件管理器中选中已下载文件
  Future<void> revealInFolder(String filePath) async {
    if (Platform.isWindows) {
      await Process.run('explorer.exe', ['/select,$filePath']);
    } else if (Platform.isMacOS) {
      await Process.run('open', ['-R', filePath]);
    } else {
      await launchUrl(Uri.file(p.dirname(filePath)), mode: LaunchMode.externalApplication);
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
