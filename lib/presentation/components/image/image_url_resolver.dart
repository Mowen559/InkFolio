import 'dart:convert';
import 'package:crypto/crypto.dart';
import '../../../core/network/http_client.dart';
import '../../../core/network/hybrid_cookie_bridge.dart';
import 'image_referer_validator.dart';

/// 图片 URL 与防盗链 Header 解析模型中立别名
typedef ImageUrlSpec = HikerImageUrl;

/// 生成包含规范化 Header 指纹的图片缓存键
String buildImageCacheKey(String url, Map<String, String>? headers) {
  if (headers == null || headers.isEmpty) return url;
  final entries = headers.entries.toList()
    ..sort((a, b) => a.key.toLowerCase().compareTo(b.key.toLowerCase()));
  final values = [
    for (final entry in entries) [entry.key.toLowerCase(), entry.value]
  ];
  final digest = sha256.convert(utf8.encode(jsonEncode(values)));
  return '$url#hiker-headers=$digest';
}

/// 图片 URL 防盗链协议解析、超清原画提纯与智能 Referer 推理中枢
class HikerImageUrl {
  final String url;
  final Map<String, String>? headers;
  final bool hasExplicitReferer;
  final bool explicitNoReferer;

  const HikerImageUrl({
    required this.url,
    this.headers,
    this.hasExplicitReferer = false,
    this.explicitNoReferer = false,
  });

  static const String _defaultImageAccept =
      'image/avif,image/webp,image/apng,image/svg+xml,image/*,*/*;q=0.8';
  static const String _desktopImageUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Safari/537.36';

  static final RegExp _atHeaderStartRegex = RegExp(
    r'@(?:Headers|Referer|User-Agent|Cookie|Origin|Accept|Host|Authorization)\s*=',
    caseSensitive: false,
  );

  static final RegExp _atHeaderSplitRegex = RegExp(
    r'(?:@|&)(?=(?:Headers|Referer|User-Agent|Cookie|Origin|Accept|Host|Authorization)\s*=)',
    caseSensitive: false,
  );

  static final RegExp _trailingHikerTagRegex = RegExp(
    r'(?:#(?:noHistory|isVideo|isMusic|fullTheme|immersiveTheme|lazyRule|noRecordHistory|noRefresh)(?:=[^#]*)?#)+\s*$',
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
    'byteimg.com': 'https://www.toutiao.com/',
    'snssdk.com': 'https://www.toutiao.com/',
    'douyinpic.com': 'https://www.douyin.com/',
    'alicdn.com': 'https://www.taobao.com/',
    '126.net': 'https://www.163.com/',
    '163.com': 'https://www.163.com/',
    'bgm.tv': 'https://bgm.tv/',
    'lain.bgm.tv': 'https://bgm.tv/',
    'bdstatic.com': 'https://www.baidu.com/',
  };

  /// 分离纯图片 URL 与海阔 `@Referer=` / `@Headers=` / `;{...}` 请求头后缀
  static ({String url, String suffix}) splitHeaderSuffix(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return const (url: '', suffix: '');
    final directiveBraceMatch = RegExp(
      r';(?:get|post|put|head)(?:;[^;{]*)?;\{',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (directiveBraceMatch != null && trimmed.endsWith('}')) {
      return (
        url: trimmed.substring(0, directiveBraceMatch.start).trim(),
        suffix: trimmed.substring(directiveBraceMatch.start).trim(),
      );
    }
    final semiBraceIdx = trimmed.indexOf(';{');
    if (semiBraceIdx != -1 && trimmed.endsWith('}')) {
      return (
        url: trimmed.substring(0, semiBraceIdx).trim(),
        suffix: trimmed.substring(semiBraceIdx).trim(),
      );
    }
    final match = _atHeaderStartRegex.firstMatch(trimmed);
    if (match != null) {
      return (
        url: trimmed.substring(0, match.start).trim(),
        suffix: trimmed.substring(match.start).trim(),
      );
    }
    return (url: trimmed, suffix: '');
  }

  static bool _hasHeaderKey(Map<String, String> headers, String key) =>
      headers.keys.any((k) => k.toLowerCase() == key.toLowerCase());

  static String? _getHeaderValue(Map<String, String> headers, String key) {
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == key.toLowerCase()) return entry.value;
    }
    return null;
  }

  static void _removeHeaderKey(Map<String, String> headers, String key) {
    headers.removeWhere((k, _) => k.toLowerCase() == key.toLowerCase());
  }

  static String? _matchKnownReferer(String url) {
    final lower = url.toLowerCase();
    for (final entry in _knownHostReferers.entries) {
      if (lower.contains(entry.key)) return entry.value;
    }
    return null;
  }

  /// 为已知强防盗链图床补全专属 Referer、浏览器 UA、图片 Accept 与站点 Cookie
  static ({Map<String, String> headers, bool guessedReferer}) applySmartHeaders(
    String url,
    Map<String, String>? rawHeaders, {
    bool explicitNoReferer = false,
    String? fallbackReferer,
  }) {
    final effective = Map<String, String>.from(rawHeaders ?? {});
    ImageRefererValidator.sanitize(effective);
    bool guessedReferer = false;

    if (!explicitNoReferer && !_hasHeaderKey(effective, 'referer')) {
      final matched = ImageRefererValidator.normalize(_matchKnownReferer(url));
      final fallback = ImageRefererValidator.normalize(fallbackReferer);
      if (matched != null) {
        effective['Referer'] = matched;
        guessedReferer = true;
      } else if (fallback != null) {
        effective['Referer'] = fallback;
        guessedReferer = true;
      }
    }

    final uri = Uri.tryParse(url);
    final host = uri?.host.trim() ?? '';
    if (!_hasHeaderKey(effective, 'user-agent')) {
      final boundUa = host.isNotEmpty
          ? HybridCookieBridge.instance.getBoundUaForHost(host)
          : null;
      effective['User-Agent'] = (boundUa != null && boundUa.isNotEmpty)
          ? boundUa
          : AppHttpClient.defaultUa;
    }
    if (!_hasHeaderKey(effective, 'accept')) {
      effective['Accept'] = _defaultImageAccept;
    }
    if (host.isNotEmpty && !_hasHeaderKey(effective, 'cookie')) {
      final cookie = HybridCookieBridge.instance.getMergedCookieForHost(host);
      if (cookie.isNotEmpty) {
        effective['Cookie'] = cookie;
      }
    }

    return (headers: effective, guessedReferer: guessedReferer);
  }

  /// 构建有序去重的防盗链重试请求头组合：首选策略 -> 同源 Referer -> 无 Referer 裸连
  static List<Map<String, String>> buildAntiHotlinkHeaderCandidates(
    String url,
    Map<String, String>? rawHeaders, {
    bool explicitReferer = false,
    bool explicitNoReferer = false,
    String? fallbackReferer,
  }) {
    final smart = applySmartHeaders(
      url,
      rawHeaders,
      explicitNoReferer: explicitNoReferer,
      fallbackReferer: fallbackReferer,
    );
    final primary = smart.headers;
    final explicitRefererLocked = explicitReferer &&
        ImageRefererValidator.normalize(
              _getHeaderValue(rawHeaders ?? {}, 'referer'),
            ) !=
            null;
    final candidates = <Map<String, String>>[primary];
    final uri = Uri.tryParse(url);
    final sameOriginReferer = (uri != null &&
            (uri.scheme == 'http' || uri.scheme == 'https') &&
            uri.host.isNotEmpty)
        ? '${uri.scheme}://${uri.host}/'
        : null;
    final primaryReferer = _getHeaderValue(primary, 'referer')?.trim() ?? '';

    void addCandidate(Map<String, String> next) {
      final key = buildImageCacheKey(url, next);
      if (candidates
          .any((existing) => buildImageCacheKey(url, existing) == key)) return;
      candidates.add(next);
    }

    if (!explicitRefererLocked &&
        sameOriginReferer != null &&
        primaryReferer != sameOriginReferer) {
      addCandidate({...primary, 'Referer': sameOriginReferer});
    }
    if (!explicitRefererLocked &&
        !_hasHeaderKey(primary, 'origin') &&
        primaryReferer.isNotEmpty) {
      final refUri = Uri.tryParse(primaryReferer);
      if (refUri != null && refUri.host.isNotEmpty) {
        addCandidate(
            {...primary, 'Origin': '${refUri.scheme}://${refUri.host}'});
      }
    }
    if (!explicitRefererLocked &&
        (primaryReferer.isNotEmpty ||
            (rawHeaders != null && _hasHeaderKey(rawHeaders, 'user-agent'))) &&
        (primary['User-Agent'] ?? '') != _desktopImageUa) {
      addCandidate({...primary, 'User-Agent': _desktopImageUa});
    }
    if (!explicitRefererLocked && primaryReferer.isNotEmpty) {
      final noRef = Map<String, String>.from(primary);
      _removeHeaderKey(noRef, 'referer');
      _removeHeaderKey(noRef, 'origin');
      addCandidate(noRef);
    }
    return candidates;
  }

  /// 多媒体海报与封面超清原图提纯引擎 (Ultra HD Clarity Promoter，严格保留 @Referer/@Headers 后缀)
  static String promoteToUltraHd(String rawUrl) {
    if (rawUrl.isEmpty) return '';
    final split = splitHeaderSuffix(rawUrl);
    var url = split.url;
    if (url.isEmpty) return '';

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
      url = url
          .replaceAll(RegExp(r'@[0-9]+[wh].*$', caseSensitive: false), '')
          .replaceAll(RegExp(r'@\w+\.webp$', caseSensitive: false), '');
    }

    // 3. 微博 / 新浪图床：thumb150 / mw690 / small 等提升为 large 原画
    if (url.contains('sinaimg.cn') || url.contains('weibo.com')) {
      url = url.replaceAll(
        RegExp(r'/(?:thumb150|thumb300|mw690|orj360|orj480|small|bmiddle)/'),
        '/large/',
      );
    }

    // 4. 微信公众号图床：/640? 提升为 /0 (无压缩母版)
    if (url.contains('qpic.cn') || url.contains('mmbiz.qpic.cn')) {
      url = url.replaceAll(RegExp(r'/640(\?.*)?$', caseSensitive: false), '/0');
    }

    // 5. 知乎图床：_b.jpg / _hd.jpg 提升为 _r.jpg（严格保留原图片扩展名）
    if (url.contains('zhimg.com')) {
      url = url.replaceAllMapped(
        RegExp(r'_(?:s|b|hd)\.(jpg|png|webp|jpeg)', caseSensitive: false),
        (m) => '_r.${m[1]}',
      );
    }

    // 6. 云厂商与通用 CDN 处理：剥离七牛 / OSS / COS 低清裁剪参数
    if (url.contains('imageView2') ||
        url.contains('imageMogr2') ||
        url.contains('x-oss-process') ||
        url.contains('x-cos-process')) {
      url = url
          .replaceAll(
              RegExp(r'[?&]imageView2/[^&#]*', caseSensitive: false), '')
          .replaceAll(
              RegExp(r'[?&]imageMogr2/[^&#]*', caseSensitive: false), '')
          .replaceAll(
              RegExp(r'[?&]x-oss-process=[^&#]*', caseSensitive: false), '')
          .replaceAll(
              RegExp(r'[?&]x-cos-process=[^&#]*', caseSensitive: false), '')
          .replaceAll('?&', '?')
          .replaceAll(RegExp(r'[?&]$'), '');
    }

    // 7. 常见影视 CMS 缩略图模式提纯
    url = url
        .replaceAll(
            RegExp(r'(?:_thumb|_small)(?=\.(?:jpg|jpeg|png|webp))',
                caseSensitive: false),
            '')
        .replaceAll(
            RegExp(r'(?:[-_]\d{2,4}x\d{2,4})(?=\.(?:jpg|jpeg|png|webp))',
                caseSensitive: false),
            '');

    // 8. 百度图片代理 (gimg*.baidu.com) 解包还原真实图床直链
    if (url.contains('baidu.com/gimg/') && url.contains('src=')) {
      final srcMatch =
          RegExp(r'[?&]src=([^&#]+)', caseSensitive: false).firstMatch(url);
      if (srcMatch != null) {
        var rawSrc = Uri.decodeComponent(srcMatch.group(1)!);
        if (!rawSrc.startsWith('http://') && !rawSrc.startsWith('https://')) {
          rawSrc = 'https://$rawSrc';
        }
        url = rawSrc;
      }
    }

    return split.suffix.isEmpty ? url : '$url${split.suffix}';
  }

  /// 解析图片防盗链协议 (支持 @Referer= / @Headers={...} / ;{Referer@...} / url;get;...;{...} 及外部 fallbackReferer)
  static HikerImageUrl parse(String? rawUrl, {String? fallbackReferer}) {
    if (rawUrl == null || rawUrl.trim().isEmpty) {
      return const HikerImageUrl(url: '');
    }

    var trimmed = rawUrl.trim();
    if (trimmed.contains('&amp;')) {
      trimmed = trimmed.replaceAll('&amp;', '&');
    }
    if (trimmed.startsWith('data:image/')) {
      return HikerImageUrl(url: trimmed);
    }
    trimmed = trimmed.replaceFirst(_trailingHikerTagRegex, '').trim();

    String cleanUrl = trimmed;
    final headers = <String, String>{};
    bool hasExplicitReferer = false;
    bool explicitNoReferer = false;

    final directiveBraceMatch = RegExp(
      r';(?:get|post|put|head)(?:;[^;{]*)?;\{',
      caseSensitive: false,
    ).firstMatch(trimmed);
    final semiBraceIdx = trimmed.indexOf(';{');
    if (directiveBraceMatch != null && trimmed.endsWith('}')) {
      cleanUrl = trimmed.substring(0, directiveBraceMatch.start).trim();
      _parseBraceHeaders(
          trimmed.substring(directiveBraceMatch.end, trimmed.length - 1).trim(),
          headers);
      hasExplicitReferer = _hasHeaderKey(headers, 'referer');
    } else if (semiBraceIdx != -1 && trimmed.endsWith('}')) {
      cleanUrl = trimmed.substring(0, semiBraceIdx).trim();
      _parseBraceHeaders(
          trimmed.substring(semiBraceIdx + 2, trimmed.length - 1).trim(),
          headers);
      hasExplicitReferer = _hasHeaderKey(headers, 'referer');
    } else {
      final match = _atHeaderStartRegex.firstMatch(trimmed);
      if (match != null) {
        cleanUrl = trimmed.substring(0, match.start).trim();
        final headerStr = trimmed.substring(match.start + 1).trim();
        explicitNoReferer = _parseAtHeaders(headerStr, headers);
        hasExplicitReferer = _hasHeaderKey(headers, 'referer');
      }
    }

    final rawReferer = _getHeaderValue(headers, 'referer');
    if (rawReferer != null) {
      final referer = ImageRefererValidator.normalize(rawReferer);
      _removeHeaderKey(headers, 'referer');
      if (referer != null) {
        headers['Referer'] = referer;
        hasExplicitReferer = true;
      } else {
        hasExplicitReferer = false;
      }
    }

    cleanUrl = cleanUrl.replaceFirstMapped(
      RegExp(r'^(https?):/{3,}', caseSensitive: false),
      (m) => '${m[1]!.toLowerCase()}://',
    );
    if (cleanUrl.startsWith('//')) {
      cleanUrl = 'https:$cleanUrl';
    }

    if (!hasExplicitReferer &&
        !explicitNoReferer &&
        cleanUrl.startsWith('http')) {
      final knownRef = _matchKnownReferer(cleanUrl);
      if (knownRef != null) {
        headers['Referer'] = knownRef;
      } else {
        final fallback = ImageRefererValidator.normalize(fallbackReferer);
        if (fallback != null) headers['Referer'] = fallback;
      }
    }
    if (cleanUrl.contains(' ')) {
      cleanUrl = cleanUrl.replaceAll(' ', '%20');
    }
    if (!_hasHeaderKey(headers, 'user-agent') && cleanUrl.startsWith('http')) {
      headers['User-Agent'] = AppHttpClient.defaultUa;
    }

    return HikerImageUrl(
      url: cleanUrl,
      headers: headers.isNotEmpty ? headers : null,
      hasExplicitReferer: hasExplicitReferer,
      explicitNoReferer: explicitNoReferer,
    );
  }

  static void _parseBraceHeaders(
      String braceContent, Map<String, String> headers) {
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
      return;
    }
    for (final part in braceContent.split('&&')) {
      final sepIdx = part.contains('@') ? part.indexOf('@') : part.indexOf('=');
      if (sepIdx > 0) {
        final k = part.substring(0, sepIdx).trim();
        final v = part.substring(sepIdx + 1).trim();
        if (k.isNotEmpty && v.isNotEmpty) headers[k] = v;
      }
    }
  }

  static bool _parseAtHeaders(String headerStr, Map<String, String> headers) {
    if (headerStr.toLowerCase().startsWith('headers=')) {
      try {
        final decoded = jsonDecode(headerStr.substring(8));
        if (decoded is Map) {
          decoded.forEach((k, v) {
            if (v != null && v.toString().isNotEmpty) {
              headers[k.toString()] = v.toString();
            }
          });
        }
      } catch (_) {}
      return false;
    }
    bool sawEmptyReferer = false;
    for (final pair in headerStr.split(_atHeaderSplitRegex)) {
      final eqIdx = pair.indexOf('=');
      if (eqIdx > 0) {
        final k = pair.substring(0, eqIdx).trim();
        final v = pair.substring(eqIdx + 1).trim();
        if (k.toLowerCase() == 'referer' && v.isEmpty) {
          sawEmptyReferer = true;
        }
        if (k.isNotEmpty && v.isNotEmpty) headers[k] = v;
      }
    }
    return sawEmptyReferer;
  }
}
