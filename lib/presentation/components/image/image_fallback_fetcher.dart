import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
// ignore: depend_on_referenced_packages
import 'package:http/http.dart' as http;
// ignore: depend_on_referenced_packages
import 'package:http/io_client.dart';
import '../../../core/network/http_client.dart';
import '../../../core/network/tls_trust_policy.dart';
import '../../../core/util/app_log_sink.dart';
import 'image_url_resolver.dart';

/// 具备防盗链 Referer 推理、容错重试与 HTML 盾页熔断的图像 FileService
class HikerHttpFileService extends FileService {
  final http.Client _client;

  HikerHttpFileService() : _client = _createDirectClient();

  static http.Client _createDirectClient() {
    final inner = HttpClient();
    inner.badCertificateCallback = (cert, host, port) =>
        TlsTrustPolicy.shouldAllowInsecureHost(host, allowThirdPartyRuleHost: true);
    inner.connectionTimeout = const Duration(seconds: 8);
    inner.userAgent = AppHttpClient.defaultUa;
    // 列表首屏常并发加载 12+ 张海报；放宽单 Host 连接数并复用长连接，避免后几张排队数秒
    inner.maxConnectionsPerHost = 16;
    inner.idleTimeout = const Duration(seconds: 20);
    return IOClient(inner);
  }

  static bool _isValidHttpImageResponse(http.StreamedResponse resp) {
    if (resp.statusCode != 200) return false;
    final ct = resp.headers['content-type']?.toLowerCase() ?? '';
    return !ct.contains('text/html') && !ct.contains('text/plain');
  }

  @override
  Future<FileServiceResponse> get(String url,
      {Map<String, String>? headers}) async {
    final candidates =
        HikerImageUrl.buildAntiHotlinkHeaderCandidates(url, headers);
    http.StreamedResponse? lastResp;
    final sw = Stopwatch()..start();

    for (final candidateHeaders in candidates) {
      try {
        final req = http.Request('GET', Uri.parse(url));
        req.headers.addAll(candidateHeaders);
        final resp = await _client.send(req);
        if (_isValidHttpImageResponse(resp)) {
          if (sw.elapsedMilliseconds >= 2500) {
            AppLogSink.fire('[HikerImage]',
                'slow-primary url=$url ms=${sw.elapsedMilliseconds}');
          }
          return HttpGetResponse(resp);
        }
        lastResp = resp;
        unawaited(resp.stream.drain().catchError((_) {}));
      } catch (_) {}
    }

    if (lastResp == null) {
      throw HttpException('Failed to connect to $url');
    }

    final contentType = lastResp.headers['content-type']?.toLowerCase() ?? '';
    throw HttpException(
      'Invalid response: status=${lastResp.statusCode}, content-type=$contentType for $url',
    );
  }
}

/// 全局高性能图像磁盘缓存管理器
class HikerImageCacheManager extends CacheManager with ImageCacheManager {
  static const key = 'hiker_image_cache';
  static final HikerImageCacheManager instance = HikerImageCacheManager._();

  HikerImageCacheManager._()
      : super(
          Config(
            key,
            stalePeriod: const Duration(days: 7),
            maxNrOfCacheObjects: 800,
            fileService: HikerHttpFileService(),
          ),
        );
}

/// 带真实 LRU 内存双阈值缓存、失败冷却熔断、并发池与魔数校验的兜底网络图片拉取器
class HikerImageFallbackFetcher {
  static final HikerImageFallbackFetcher instance =
      HikerImageFallbackFetcher._();
  HikerImageFallbackFetcher._();

  static const int maxCacheCount = 240;
  static const int maxCacheBytes = 48 * 1024 * 1024; // 48MB 内存硬上限，防止高清原图 OOM
  static const int _maxConcurrent = 16;
  static const Duration failureCooldown = Duration(seconds: 30);

  final LinkedHashMap<String, Uint8List> _memCache =
      LinkedHashMap<String, Uint8List>();
  final Map<String, DateTime> _failedCooldownMap = {};
  final Map<String, Future<Uint8List?>> _inFlight = {};
  final Queue<Completer<void>> _waitQueue = Queue<Completer<void>>();
  int _currentCacheBytes = 0;
  int _activeCount = 0;

  int get cachedEntryCount => _memCache.length;
  int get cachedTotalBytes => _currentCacheBytes;

  /// 清空内存缓存与失败冷却表
  void clearCache() {
    _memCache.clear();
    _failedCooldownMap.clear();
    _currentCacheBytes = 0;
  }

  /// 兼容历史调用入口的内存缓存清理别名
  void clearMemory() => clearCache();

  /// 读取内存缓存并刷新真实 LRU 访问位次
  Uint8List? getCached(String url, [Map<String, String>? headers]) {
    final key = buildImageCacheKey(url, headers);
    final hit = _memCache.remove(key);
    if (hit != null) {
      _memCache[key] = hit;
    }
    return hit;
  }

  /// 检查目标键是否处于失败冷却期（30 秒内防重复轰炸坏图）
  bool isInFailureCooldown(String url, [Map<String, String>? headers]) {
    final key = buildImageCacheKey(url, headers);
    final failedAt = _failedCooldownMap[key];
    if (failedAt == null) return false;
    if (DateTime.now().difference(failedAt) >= failureCooldown) {
      _failedCooldownMap.remove(key);
      return false;
    }
    return true;
  }

  /// 显式写入 LRU 缓存（自动执行条目数 + 字节数双阈值淘汰）
  void putCache(String url, Uint8List bytes, [Map<String, String>? headers]) {
    final key = buildImageCacheKey(url, headers);
    _putCacheByKey(key, bytes);
  }

  /// 标记指定 URL 拉取失败进入冷却期
  void markFailed(String url, [Map<String, String>? headers]) {
    final key = buildImageCacheKey(url, headers);
    _failedCooldownMap[key] = DateTime.now();
  }

  Future<Uint8List?> fetchBytes(
    String url,
    Map<String, String>? headers, {
    bool explicitReferer = false,
    bool explicitNoReferer = false,
    String? fallbackReferer,
    bool bypassFailureCooldown = false,
  }) {
    final hit = getCached(url, headers);
    if (hit != null) return Future.value(hit);

    if (!bypassFailureCooldown && isInFailureCooldown(url, headers)) {
      return Future.value(null);
    }

    final key = buildImageCacheKey(url, headers);
    return _inFlight.putIfAbsent(key, () async {
      await _acquireSlot();
      try {
        final bytes = await _doFetch(
          url,
          headers,
          explicitReferer: explicitReferer,
          explicitNoReferer: explicitNoReferer,
          fallbackReferer: fallbackReferer,
        );
        if (bytes != null && isValidImageBytes(bytes)) {
          _failedCooldownMap.remove(key);
          _putCacheByKey(key, bytes);
          unawaited(
            Future(() async {
              try {
                await HikerImageCacheManager.instance
                    .putFile(url, bytes, key: key);
              } catch (_) {}
            }),
          );
          return bytes;
        }
        _failedCooldownMap[key] = DateTime.now();
        return null;
      } catch (_) {
        _failedCooldownMap[key] = DateTime.now();
        return null;
      } finally {
        _releaseSlot();
        _inFlight.remove(key);
      }
    });
  }

  Future<void> _acquireSlot() async {
    if (_activeCount < _maxConcurrent) {
      _activeCount++;
      return;
    }
    final completer = Completer<void>();
    _waitQueue.add(completer);
    await completer.future;
  }

  void _releaseSlot() {
    if (_waitQueue.isNotEmpty) {
      _waitQueue.removeFirst().complete();
    } else if (_activeCount > 0) {
      _activeCount--;
    }
  }

  void _putCacheByKey(String key, Uint8List bytes) {
    final existing = _memCache.remove(key);
    if (existing != null) {
      _currentCacheBytes -= existing.lengthInBytes;
    }
    _memCache[key] = bytes;
    _currentCacheBytes += bytes.lengthInBytes;

    while (_memCache.length > maxCacheCount ||
        (_currentCacheBytes > maxCacheBytes && _memCache.length > 1)) {
      final oldestKey = _memCache.keys.first;
      final removed = _memCache.remove(oldestKey);
      if (removed != null) _currentCacheBytes -= removed.lengthInBytes;
    }
  }

  Future<Uint8List?> _doFetch(
    String url,
    Map<String, String>? headers, {
    bool explicitReferer = false,
    bool explicitNoReferer = false,
    String? fallbackReferer,
  }) async {
    final candidates = HikerImageUrl.buildAntiHotlinkHeaderCandidates(
      url,
      headers,
      explicitReferer: explicitReferer,
      explicitNoReferer: explicitNoReferer,
      fallbackReferer: fallbackReferer,
    );

    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      final executable = Platform.isWindows ? 'curl.exe' : 'curl';
      for (final effectiveHeaders in candidates) {
        final directBytes =
            await _runCurl(executable, url, effectiveHeaders, noProxy: true);
        if (directBytes != null) return directBytes;
        final proxiedBytes =
            await _runCurl(executable, url, effectiveHeaders, noProxy: false);
        if (proxiedBytes != null) return proxiedBytes;
      }
    }

    for (final effectiveHeaders in candidates) {
      try {
        final resp = await AppHttpClient.instance.dio.get<List<int>>(
          url,
          options: Options(
            responseType: ResponseType.bytes,
            headers: effectiveHeaders,
            receiveTimeout: const Duration(seconds: 10),
          ),
        );
        if (resp.data != null) {
          final bytes = Uint8List.fromList(resp.data!);
          if (isValidImageBytes(bytes)) return bytes;
        }
      } catch (_) {}
    }
    return null;
  }

  Future<Uint8List?> _runCurl(
    String executable,
    String url,
    Map<String, String> headers, {
    required bool noProxy,
  }) async {
    final args = <String>[
      '-s',
      '-L',
      '-k',
      if (noProxy) ...['--noproxy', '*'],
      '--fail',
      '--max-time',
      '12',
      '--connect-timeout',
      '5',
    ];
    headers.forEach((k, v) => args.addAll(['-H', '$k: $v']));
    args.add(url);

    try {
      final res = await Process.run(executable, args,
          runInShell: false, stdoutEncoding: null);
      if (res.exitCode == 0 && res.stdout is List<int>) {
        final b = Uint8List.fromList(res.stdout as List<int>);
        if (isValidImageBytes(b)) return b;
      }
    } catch (_) {}
    return null;
  }

  /// 校验是否为合法图片二进制头（JPEG / PNG / GIF / WebP / BMP / ICO / AVIF-HEIF / SVG）
  static bool isValidImageBytes(Uint8List bytes) {
    if (bytes.length < 4) return false;
    // JPEG: FF D8
    if (bytes[0] == 0xFF && bytes[1] == 0xD8) return true;
    // PNG: 89 50 4E 47
    if (bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) return true;
    // GIF: GIF8
    if (bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x38) return true;
    // ICO: 00 00 01 00
    if (bytes[0] == 0x00 &&
        bytes[1] == 0x00 &&
        bytes[2] == 0x01 &&
        bytes[3] == 0x00) return true;
    // BMP: BM
    if (bytes[0] == 0x42 && bytes[1] == 0x4D) return true;
    if (bytes.length >= 12) {
      // WebP: RIFF....WEBP
      if (bytes[0] == 0x52 &&
          bytes[1] == 0x49 &&
          bytes[2] == 0x46 &&
          bytes[3] == 0x46 &&
          bytes[8] == 0x57 &&
          bytes[9] == 0x45 &&
          bytes[10] == 0x42 &&
          bytes[11] == 0x50) {
        return true;
      }
      // AVIF / HEIF: ....ftyp
      if (bytes[4] == 0x66 &&
          bytes[5] == 0x74 &&
          bytes[6] == 0x79 &&
          bytes[7] == 0x70) {
        return true;
      }
    }
    // SVG 文本头校验（排除普通 HTML 盾页）
    try {
      final headLen = bytes.length > 256 ? 256 : bytes.length;
      final prefix = utf8
          .decode(bytes.sublist(0, headLen), allowMalformed: true)
          .trimLeft()
          .toLowerCase();
      if (prefix.startsWith('<svg') ||
          (prefix.startsWith('<?xml') && prefix.contains('<svg'))) {
        return true;
      }
    } catch (_) {}
    return false;
  }
}
