import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import '../../core/network/http_client.dart';

String _imageCacheKey(String url, Map<String, String>? headers) {
  if (headers == null || headers.isEmpty) return url;
  final entries = headers.entries.toList()
    ..sort((a, b) => a.key.toLowerCase().compareTo(b.key.toLowerCase()));
  final values = [for (final entry in entries) [entry.key.toLowerCase(), entry.value]];
  final digest = sha256.convert(utf8.encode(jsonEncode(values)));
  return '$url#hiker-headers=$digest';
}

/// 海阔视界图片直连 FileService
/// 强制 DIRECT 直连请求，避免系统代理将国内影视图床请求转发至海外机房导致 Cloudflare 302 block.html
/// 同时校验 content-type 防止非图片网页内容污染缓存并造成解码器 Invalid image data 报错
class HikerHttpFileService extends FileService {
  final http.Client _client;

  HikerHttpFileService() : _client = _createDirectClient();

  static http.Client _createDirectClient() {
    final inner = HttpClient();
    inner.badCertificateCallback = (cert, host, port) => true;
    inner.connectionTimeout = const Duration(seconds: 8);
    inner.userAgent = AppHttpClient.defaultUa;
    // 允许遵循系统代理设置，防止境外图床在开启系统代理时被强制直连导致超时

    return IOClient(inner);
  }

  @override
  Future<FileServiceResponse> get(String url, {Map<String, String>? headers}) async {
    final effectiveHeaders = Map<String, String>.from(headers ?? {});

    // 智能防盗链 Referer 补全（仅针对已知强校验图床补充专属 Referer，未知域名不盲目强塞）
    if (!effectiveHeaders.keys.any((k) => k.toLowerCase() == 'referer')) {
      final lower = url.toLowerCase();
      if (lower.contains('doubanio.com') || lower.contains('douban.com')) {
        effectiveHeaders['Referer'] = 'https://movie.douban.com/';
      } else if (lower.contains('bilivideo.com') || lower.contains('hdslb.com')) {
        effectiveHeaders['Referer'] = 'https://www.bilibili.com/';
      } else if (lower.contains('sinaimg.cn') || lower.contains('weibo.com')) {
        effectiveHeaders['Referer'] = 'https://weibo.com/';
      } else if (lower.contains('zhimg.com')) {
        effectiveHeaders['Referer'] = 'https://www.zhihu.com/';
      }
    }
    if (!effectiveHeaders.keys.any((k) => k.toLowerCase() == 'user-agent')) {
      effectiveHeaders['User-Agent'] = AppHttpClient.defaultUa;
    }

    http.StreamedResponse? httpResponse;
    try {
      final req = http.Request('GET', Uri.parse(url));
      req.headers.addAll(effectiveHeaders);
      httpResponse = await _client.send(req);
    } catch (_) {}

    // 只对客户端补全的 Referer 尝试省略后重试。
    final guessedReferer = effectiveHeaders.containsKey('Referer') &&
        !(headers?.keys.any((key) => key.toLowerCase() == 'referer') ?? false);
    if (guessedReferer && (httpResponse == null ||
        httpResponse.statusCode != 200 ||
        (httpResponse.headers['content-type']?.toLowerCase().contains('text/html') ?? false))) {
      try {
        final retryReq = http.Request('GET', Uri.parse(url));
        effectiveHeaders.forEach((k, v) {
          if (k.toLowerCase() != 'referer') {
            retryReq.headers[k] = v;
          }
        });
        final retryResp = await _client.send(retryReq);
        if (retryResp.statusCode == 200) {
          final ct = retryResp.headers['content-type']?.toLowerCase() ?? '';
          if (!ct.contains('text/html') && !ct.contains('text/plain')) {
            return HttpGetResponse(retryResp);
          }
        }
      } catch (_) {}
    }

    if (httpResponse == null) {
      throw HttpException('Failed to connect to $url');
    }

    final contentType = httpResponse.headers['content-type']?.toLowerCase() ?? '';
    if (httpResponse.statusCode != 200 || contentType.contains('text/html') || contentType.contains('text/plain')) {
      throw HttpException('Invalid response: status=${httpResponse.statusCode}, content-type=$contentType for $url');
    }

    return HttpGetResponse(httpResponse);
  }
}

/// 专用于海阔视界的全局高性能图片缓存管理器
/// 具备：强制国内直连穿透代理、同源防盗链 Referer 补全、非法 HTML 盾页熔断、磁盘持久化文件缓存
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

/// 海阔视界图片 URL 与防盗链 Header 解析模型
class HikerImageUrl {
  final String url;
  final Map<String, String>? headers;

  const HikerImageUrl({required this.url, this.headers});

  static final RegExp _atHeaderStartRegex = RegExp(
    r'@(?:Headers|Referer|User-Agent|Cookie|Origin|Accept|Host|Authorization)\s*=',
    caseSensitive: false,
  );

  static final RegExp _atHeaderSplitRegex = RegExp(
    r'(?:@|&)(?=(?:Headers|Referer|User-Agent|Cookie|Origin|Accept|Host|Authorization)\s*=)',
    caseSensitive: false,
  );

  static const Map<String, String> _knownHostReferers = {
    'doubanio.com': 'https://movie.douban.com/',
    'douban.com': 'https://movie.douban.com/',
    'bilivideo.com': 'https://www.bilibili.com/',
    'hdslb.com': 'https://www.bilibili.com/',
    'sinaimg.cn': 'https://weibo.com/',
    'weibo.com': 'https://weibo.com/',
    'zhimg.com': 'https://www.zhihu.com/',
    'mmbiz.qpic.cn': 'https://mp.weixin.qq.com/',
    'qpic.cn': 'https://mp.weixin.qq.com/',
    'iqiyipic.com': 'https://www.iqiyi.com/',
    'ykimg.com': 'https://www.youku.com/',
    'mgtv.com': 'https://www.mgtv.com/',
    'gtimg.com': 'https://v.qq.com/',
    'gtimg.cn': 'https://v.qq.com/',
    'pstatp.com': 'https://www.toutiao.com/',
    'toutiaoimg.com': 'https://www.toutiao.com/',
    'bdstatic.com': 'https://www.baidu.com/',
  };

  /// 海阔视界多媒体海报与封面超清原图提纯引擎 (Ultra HD Clarity Promoter)
  static String promoteToUltraHd(String rawUrl) {
    if (rawUrl.isEmpty) return '';
    var url = rawUrl.trim();

    // 1. 豆瓣电影海报：s_ratio/m_ratio 提升为 l_ratio 超清原画
    if (url.contains('doubanio.com') || url.contains('douban.com')) {
      url = url
          .replaceAll('/s_ratio_poster/', '/l_ratio_poster/')
          .replaceAll('/m_ratio_poster/', '/l_ratio_poster/')
          .replaceAll('/s_ratio_celebrity/', '/l_ratio_celebrity/')
          .replaceAll('/m_ratio_celebrity/', '/l_ratio_celebrity/');
    }

    // 2. 哔哩哔哩 (hdslb / bilivideo)：剥离 @320w_200h 等缩略图裁剪指令
    if (url.contains('hdslb.com') || url.contains('bilibili.com')) {
      url = url.replaceAll(RegExp(r'@[0-9]+[wh].*$', caseSensitive: false), '').replaceAll(RegExp(r'@\w+\.webp$', caseSensitive: false), '');
    }

    // 3. 微博 / 新浪图床：thumb150 / mw690 / small 等提升为 large 原画
    if (url.contains('sinaimg.cn') || url.contains('weibo.com')) {
      url = url.replaceAll(RegExp(r'/(?:thumb150|thumb300|mw690|orj360|orj480|small|bmiddle)/'), '/large/');
    }

    // 4. 微信公众号图床：/640? 提升为 /0 (无压缩母版)
    if (url.contains('qpic.cn') || url.contains('mmbiz.qpic.cn')) {
      url = url.replaceAll(RegExp(r'/640(\?.*)?$', caseSensitive: false), '/0');
    }

    // 5. 知乎图床：_b.jpg / _hd.jpg 提升为 _r.jpg (最高质量)
    if (url.contains('zhimg.com')) {
      url = url.replaceAll(RegExp(r'_[sbhd]\.(jpg|png|webp|jpeg)', caseSensitive: false), '_r.');
    }

    // 6. 云厂商与通用 CDN 处理：剥离七牛 imageView2 / 又拍云 / 阿里 OSS / 腾讯 COS 的低清限制参数
    if (url.contains('imageView2') || url.contains('imageMogr2') || url.contains('x-oss-process') || url.contains('x-cos-process')) {
      url = url
          .replaceAll(RegExp(r'[?&]imageView2/[^&#]*', caseSensitive: false), '')
          .replaceAll(RegExp(r'[?&]imageMogr2/[^&#]*', caseSensitive: false), '')
          .replaceAll(RegExp(r'[?&]x-oss-process=[^&#]*', caseSensitive: false), '')
          .replaceAll(RegExp(r'[?&]x-cos-process=[^&#]*', caseSensitive: false), '')
          .replaceAll('?&', '?')
          .replaceAll(RegExp(r'[?&]$'), '');
    }

    // 7. 常见影视 CMS 缩略图模式提纯（如 _thumb.jpg, _small.jpg, _300x400.jpg 等）
    url = url
        .replaceAll(RegExp(r'(?:_thumb|_small)(?=\.(?:jpg|jpeg|png|webp))', caseSensitive: false), '')
        .replaceAll(RegExp(r'(?:[-_]\d{2,4}x\d{2,4})(?=\.(?:jpg|jpeg|png|webp))', caseSensitive: false), '');

    // 8. 百度图片代理 (gimg*.baidu.com) 智能解包：剥离失效反向代理壳，还原真实图床直链
    if (url.contains('baidu.com/gimg/') && url.contains('src=')) {
      final srcMatch = RegExp(r'[?&]src=([^&#]+)', caseSensitive: false).firstMatch(url);
      if (srcMatch != null) {
        var rawSrc = Uri.decodeComponent(srcMatch.group(1)!);
        if (!rawSrc.startsWith('http://') && !rawSrc.startsWith('https://')) {
          rawSrc = 'https://$rawSrc';
        }
        url = rawSrc;
      }
    }

    return url;
  }

  /// 解析海阔视界图片协议 (如 url@Referer=https://xxx@User-Agent=xxx 或 url@Headers={...} 或 url;{Referer@...})
  static HikerImageUrl parse(String? rawUrl) {
    if (rawUrl == null || rawUrl.trim().isEmpty) {
      return const HikerImageUrl(url: '');
    }

    var trimmed = rawUrl.trim();
    // 关键修复：解码 HTML 实体（&amp; -> &），防止百度图片代理 (gimg0.baidu.com) 等查询参数被转义破坏触发 400 Bad Request
    if (trimmed.contains('&amp;')) {
      trimmed = trimmed.replaceAll('&amp;', '&');
    }
    if (trimmed.startsWith('data:image/')) {
      return HikerImageUrl(url: trimmed);
    }

    String cleanUrl = trimmed;
    final headers = <String, String>{};

    // 1. 优先处理 ; { ... } 形式（如 url;{Referer@https://...&&User-Agent@...} 或 url;{"Referer":"..."}）
    final semiBraceIdx = trimmed.indexOf(';{');
    if (semiBraceIdx != -1 && trimmed.endsWith('}')) {
      cleanUrl = trimmed.substring(0, semiBraceIdx).trim();
      final braceContent = trimmed.substring(semiBraceIdx + 2, trimmed.length - 1).trim();
      if (braceContent.startsWith('"') || braceContent.startsWith("'")) {
        try {
          final decoded = jsonDecode('{$braceContent}');
          if (decoded is Map) {
            decoded.forEach((k, v) {
              if (v != null && v.toString().isNotEmpty) {
                headers[k.toString()] = v.toString();
              }
            });
          }
        } catch (_) {}
      } else {
        for (final part in braceContent.split('&&')) {
          final sepIdx = part.contains('@') ? part.indexOf('@') : part.indexOf('=');
          if (sepIdx > 0) {
            final k = part.substring(0, sepIdx).trim();
            final v = part.substring(sepIdx + 1).trim();
            if (k.isNotEmpty && v.isNotEmpty) {
              headers[k] = v;
            }
          }
        }
      }
    } else {
      // 2. 处理 @Key=Value 格式，精准匹配已知 Header 键避免误截断 CDN 图片后缀（如 @100w_100h）
      final match = _atHeaderStartRegex.firstMatch(trimmed);
      if (match != null) {
        cleanUrl = trimmed.substring(0, match.start).trim();
        final headerStr = trimmed.substring(match.start + 1).trim();

        if (headerStr.toLowerCase().startsWith('headers=')) {
          try {
            final jsonStr = headerStr.substring(8);
            final decoded = jsonDecode(jsonStr);
            if (decoded is Map) {
              decoded.forEach((k, v) {
                if (v != null && v.toString().isNotEmpty) {
                  headers[k.toString()] = v.toString();
                }
              });
            }
          } catch (_) {}
        } else {
          final pairs = headerStr.split(_atHeaderSplitRegex);
          for (final pair in pairs) {
            final eqIdx = pair.indexOf('=');
            if (eqIdx > 0) {
              final k = pair.substring(0, eqIdx).trim();
              final v = pair.substring(eqIdx + 1).trim();
              if (k.isNotEmpty && v.isNotEmpty) {
                headers[k] = v;
              }
            }
          }
        }
      }
    }

    // 3. 补全协议相对路径
    if (cleanUrl.startsWith('//')) {
      cleanUrl = 'https:$cleanUrl';
    }

    // 4. 确保默认携带浏览器 UA，防止图床/Cloudflare 拦截 Dart 默认 UA
    final hasUa = headers.keys.any((k) => k.toLowerCase() == 'user-agent');
    if (!hasUa && cleanUrl.startsWith('http')) {
      headers['User-Agent'] = AppHttpClient.defaultUa;
    }

    // 5. 智能匹配已知防盗链图床（如新浪微博 sinaimg.cn、豆瓣、B站等）补全专属 Referer，杜绝 403 Forbidden
    final hasReferer = headers.keys.any((k) => k.toLowerCase() == 'referer');
    if (!hasReferer && cleanUrl.startsWith('http')) {
      final lower = cleanUrl.toLowerCase();
      for (final entry in _knownHostReferers.entries) {
        if (lower.contains(entry.key)) {
          headers['Referer'] = entry.value;
          break;
        }
      }
    }

    return HikerImageUrl(
      url: cleanUrl,
      headers: headers.isNotEmpty ? headers : null,
    );
  }
}

/// 海阔视界通用网络图片组件 (HikerImage)
/// 具备：自动剥离 @Referer / @Headers 防盗链参数、协议补全、Base64 内联图支持、优雅占位与错误日志 Fallback
class HikerImage extends StatelessWidget {
  final String? imageUrl;
  final BoxFit fit;
  final double? width;
  final double? height;
  final BorderRadius? borderRadius;
  final Widget? placeholder;
  final Widget? errorWidget;

  const HikerImage({
    super.key,
    required this.imageUrl,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.borderRadius,
    this.placeholder,
    this.errorWidget,
  });

  @override
  Widget build(BuildContext context) {
    final parsed = HikerImageUrl.parse(imageUrl);

    if (parsed.url.isEmpty || parsed.url.startsWith('hiker://images/null')) {
      return _buildFallback(context);
    }

    // 支持 data:image/...;base64,... 内联图片（常用于规则内联验证码或图标）
    if (parsed.url.startsWith('data:image/')) {
      final commaIdx = parsed.url.indexOf(',');
      if (commaIdx != -1) {
        try {
          final Uint8List bytes = base64Decode(parsed.url.substring(commaIdx + 1).trim());
          Widget memImg = Image.memory(
            bytes,
            fit: fit,
            width: width,
            height: height,
            errorBuilder: (ctx, err, stack) => errorWidget ?? _buildFallback(context),
          );
          if (borderRadius != null) {
            memImg = ClipRRect(borderRadius: borderRadius!, child: memImg);
          }
          return memImg;
        } catch (_) {
          return errorWidget ?? _buildFallback(context);
        }
      }
    }

    if (!parsed.url.startsWith('http://') && !parsed.url.startsWith('https://')) {
      return _buildFallback(context);
    }

    final cacheKey = _imageCacheKey(parsed.url, parsed.headers);
    final cachedBytes = HikerImageFallbackFetcher.instance.getCached(parsed.url, parsed.headers);
    final int cacheW = width != null ? (width! * 1.5).toInt().clamp(120, 600) : 500;
    final int? cacheH = height != null ? (height! * 1.5).toInt().clamp(160, 900) : null;

    if (cachedBytes != null) {
      Widget memImg = Image.memory(
        cachedBytes,
        fit: fit,
        width: width,
        height: height,
        cacheWidth: cacheW,
        cacheHeight: cacheH,
        errorBuilder: (ctx, err, stack) => errorWidget ?? _buildFallback(context),
      );
      if (borderRadius != null) {
        memImg = ClipRRect(borderRadius: borderRadius!, child: memImg);
      }
      return memImg;
    }

    Widget imageWidget = CachedNetworkImage(
      imageUrl: parsed.url,
      cacheKey: cacheKey,
      httpHeaders: parsed.headers,
      cacheManager: HikerImageCacheManager.instance,
      fit: fit,
      width: width,
      height: height,
      memCacheWidth: cacheW,
      memCacheHeight: cacheH,
      placeholder: (ctx, url) =>
          placeholder ??
          Container(
            color: Theme.of(context).colorScheme.surfaceContainerHighest.withOpacity(0.3),
            child: const Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          ),
      errorWidget: (ctx, url, error) {
        // 静默清理可能被缓存的 HTML 盾页/无效响应，防止后续持续命中坏缓存
        HikerImageCacheManager.instance.removeFile(cacheKey);
        return _FallbackFetchImage(
          url: url,
          headers: parsed.headers,
          fit: fit,
          width: width,
          height: height,
          fallback: errorWidget ?? _buildFallback(context),
        );
      },
    );

    if (borderRadius != null) {
      imageWidget = ClipRRect(
        borderRadius: borderRadius!,
        child: imageWidget,
      );
    }

    return imageWidget;
  }

  Widget _buildFallback(BuildContext context) {
    return Container(
      width: width,
      height: height,
      color: Theme.of(context).colorScheme.surfaceContainerHighest.withOpacity(0.3),
      child: Icon(
        Icons.movie_outlined,
        color: Theme.of(context).hintColor.withOpacity(0.4),
        size: 28,
      ),
    );
  }
}

/// 兜底图片拉取组件：主通道返回非图片数据（如 Cloudflare 盾页导致 Invalid image data）时，
/// 桌面端自动通过 curl --noproxy *（直连 + 同源 Referer）异步拉取真实图片字节渲染
class _FallbackFetchImage extends StatefulWidget {
  final String url;
  final Map<String, String>? headers;
  final BoxFit fit;
  final double? width;
  final double? height;
  final Widget fallback;

  const _FallbackFetchImage({
    required this.url,
    required this.headers,
    required this.fit,
    required this.width,
    required this.height,
    required this.fallback,
  });

  @override
  State<_FallbackFetchImage> createState() => _FallbackFetchImageState();
}

class _FallbackFetchImageState extends State<_FallbackFetchImage> {
  Uint8List? _bytes;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _FallbackFetchImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _bytes = null;
      _loading = true;
      _load();
    }
  }

  Future<void> _load() async {
    final bytes = await HikerImageFallbackFetcher.instance.fetchBytes(widget.url, widget.headers);
    if (!mounted) return;
    setState(() {
      _bytes = bytes;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_bytes != null) {
      final int cacheW = widget.width != null ? (widget.width! * 1.5).toInt().clamp(120, 600) : 500;
      final int? cacheH = widget.height != null ? (widget.height! * 1.5).toInt().clamp(160, 900) : null;
      return Image.memory(
        _bytes!,
        fit: widget.fit,
        width: widget.width,
        height: widget.height,
        cacheWidth: cacheW,
        cacheHeight: cacheH,
        errorBuilder: (_, __, ___) => widget.fallback,
      );
    }
    if (_loading) {
      return Container(
        width: widget.width,
        height: widget.height,
        color: Theme.of(context).colorScheme.surfaceContainerHighest.withOpacity(0.3),
        child: const Center(
          child: SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    return widget.fallback;
  }
}

/// 带内存 LRU 缓存、并发池与图片魔数校验的兜底网络拉取器
class HikerImageFallbackFetcher {
  static final HikerImageFallbackFetcher instance = HikerImageFallbackFetcher._();
  HikerImageFallbackFetcher._();

  static const int _maxCacheCount = 100;
  static const int _maxConcurrent = 16;
  static int get maxCacheCount => _maxCacheCount;

  final LinkedHashMap<String, Uint8List> _memCache = LinkedHashMap<String, Uint8List>();
  final Map<String, Future<Uint8List?>> _inFlight = {};
  final Queue<Completer<void>> _waitQueue = Queue<Completer<void>>();
  int _activeCount = 0;

  int get cachedEntryCount => _memCache.length;

  /// 清空内存中的图片原始字节缓存（在规则切换、进入后台或低内存预警时协同 GC）
  void clearMemory() {
    _memCache.clear();
  }

  final Map<String, int> _failureCooldownMap = {};

  bool isInFailureCooldown(String url) {
    final expire = _failureCooldownMap[url];
    if (expire == null) return false;
    if (DateTime.now().millisecondsSinceEpoch > expire) {
      _failureCooldownMap.remove(url);
      return false;
    }
    return true;
  }

  void markFailed(String url, [int cooldownMs = 30000]) {
    _failureCooldownMap[url] = DateTime.now().millisecondsSinceEpoch + cooldownMs;
  }

  void putCache(String url, Uint8List bytes, [Map<String, String>? headers]) =>
      _putCache(_imageCacheKey(url, headers), bytes);

  Uint8List? getCached(String url, [Map<String, String>? headers]) =>
      _memCache[_imageCacheKey(url, headers)];

  Future<Uint8List?> fetchBytes(String url, Map<String, String>? headers) {
    final key = _imageCacheKey(url, headers);
    final hit = _memCache[key];
    if (hit != null) return Future.value(hit);

    return _inFlight.putIfAbsent(key, () async {
      await _acquireSlot();
      try {
        final bytes = await _doFetch(url, headers);
        if (bytes != null && isValidImageBytes(bytes)) {
          _putCache(key, bytes);
          // 异步回写持久化磁盘缓存，后续进入页面即可秒开
          unawaited(
            Future(() async {
              try {
                await HikerImageCacheManager.instance.putFile(url, bytes, key: key);
              } catch (_) {}
            }),
          );
          return bytes;
        }
        return null;
      } catch (_) {
        // 静默容错，不污染控制台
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
      final next = _waitQueue.removeFirst();
      next.complete();
    } else if (_activeCount > 0) {
      _activeCount--;
    }
  }

  void _putCache(String url, Uint8List bytes) {
    if (_memCache.length >= _maxCacheCount) {
      _memCache.remove(_memCache.keys.first);
    }
    _memCache[url] = bytes;
  }

  Future<Uint8List?> _doFetch(String url, Map<String, String>? headers) async {
    final effectiveHeaders = Map<String, String>.from(headers ?? {});
    final lower = url.toLowerCase();
    if (!effectiveHeaders.keys.any((k) => k.toLowerCase() == 'referer')) {
      if (lower.contains('doubanio.com') || lower.contains('douban.com')) {
        effectiveHeaders['Referer'] = 'https://movie.douban.com/';
      } else if (lower.contains('bilivideo.com') || lower.contains('hdslb.com')) {
        effectiveHeaders['Referer'] = 'https://www.bilibili.com/';
      } else if (lower.contains('sinaimg.cn') || lower.contains('weibo.com')) {
        effectiveHeaders['Referer'] = 'https://weibo.com/';
      } else if (lower.contains('zhimg.com')) {
        effectiveHeaders['Referer'] = 'https://www.zhihu.com/';
      }
    }
    if (!effectiveHeaders.keys.any((k) => k.toLowerCase() == 'user-agent')) {
      effectiveHeaders['User-Agent'] = AppHttpClient.defaultUa;
    }

    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      final executable = Platform.isWindows ? 'curl.exe' : 'curl';

      // 阶段 1: 直连模式 (--noproxy "*")
      final directArgs = <String>[
        '-s',
        '-L',
        '--noproxy',
        '*',
        '--fail',
        '--max-time',
        '8',
        '--connect-timeout',
        '3',
      ];
      effectiveHeaders.forEach((k, v) {
        directArgs.addAll(['-H', '$k: $v']);
      });
      directArgs.add(url);

      try {
        final res = await Process.run(executable, directArgs, runInShell: false, stdoutEncoding: null);
        if (res.exitCode == 0 && res.stdout is List<int>) {
          final b = Uint8List.fromList(res.stdout as List<int>);
          if (isValidImageBytes(b)) return b;
        }
      } catch (_) {}

      // 系统代理重试保留规则提供的请求头。
      final proxyArgs = <String>[
        '-s',
        '--fail',
        '-L',
        '--max-time',
        '8',
        '--connect-timeout',
        '3',
      ];
      effectiveHeaders.forEach((k, v) {
        proxyArgs.addAll(['-H', '$k: $v']);
      });
      proxyArgs.add(url);

      try {
        final res = await Process.run(executable, proxyArgs, runInShell: false, stdoutEncoding: null);
        if (res.exitCode == 0 && res.stdout is List<int>) {
          final b = Uint8List.fromList(res.stdout as List<int>);
          if (isValidImageBytes(b)) return b;
        }
      } catch (_) {}

      return null;
    }

    final resp = await AppHttpClient.instance.dio.get<List<int>>(
      url,
      options: Options(
        responseType: ResponseType.bytes,
        headers: effectiveHeaders,
        receiveTimeout: const Duration(seconds: 10),
      ),
    );
    if (resp.data != null) {
      return Uint8List.fromList(resp.data!);
    }
    return null;
  }

  /// 校验是否为合法图片二进制头（JPEG / PNG / GIF / WebP / BMP / AVIF-HEIF）
  static bool isValidImageBytes(Uint8List bytes) {
    if (bytes.length < 4) return false;
    // ICO: 00 00 01 00
    if (bytes[0] == 0x00 && bytes[1] == 0x00 && bytes[2] == 0x01 && bytes[3] == 0x00) return true;
    // JPEG: FF D8
    if (bytes[0] == 0xFF && bytes[1] == 0xD8) return true;
    // PNG: 89 50 4E 47
    if (bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47) return true;
    // GIF: GIF8
    if (bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x38) return true;
    // SVG: 包含 <svg
    if (bytes.length >= 4) {
      final prefix = String.fromCharCodes(bytes.take(256)).toLowerCase();
      if (prefix.contains('<svg')) return true;
    }
    if (bytes.length < 12) return false;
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
    // BMP: BM
    if (bytes[0] == 0x42 && bytes[1] == 0x4D) return true;
    // AVIF / HEIF: ....ftyp
    if (bytes[4] == 0x66 && bytes[5] == 0x74 && bytes[6] == 0x79 && bytes[7] == 0x70) return true;
    return false;
  }
}
