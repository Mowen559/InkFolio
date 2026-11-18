import 'dart:convert';
import 'package:crypto/crypto.dart';
import '../../../core/network/http_client.dart';

/// 图片 URL 与防盗链 Header 解析模型中立别名
typedef ImageUrlSpec = HikerImageUrl;

/// 生成包含规范化 Header 指纹的图片缓存键
String buildImageCacheKey(String url, Map<String, String>? headers) {
  if (headers == null || headers.isEmpty) return url;
  final entries = headers.entries.toList()
    ..sort((a, b) => a.key.toLowerCase().compareTo(b.key.toLowerCase()));
  final values = [for (final entry in entries) [entry.key.toLowerCase(), entry.value]];
  final digest = sha256.convert(utf8.encode(jsonEncode(values)));
  return '$url#hiker-headers=$digest';
}

/// 图片 URL 防盗链协议解析、超清原画提纯与智能 Referer 推理中枢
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
  };

  /// 为已知强防盗链图床补全专属 Referer 与默认浏览器 UA（不覆盖调用方显式指定值）
  static ({Map<String, String> headers, bool guessedReferer}) applySmartHeaders(
    String url,
    Map<String, String>? rawHeaders,
  ) {
    final effective = Map<String, String>.from(rawHeaders ?? {});
    bool guessedReferer = false;

    final hasExplicitReferer = effective.keys.any((k) => k.toLowerCase() == 'referer');
    if (!hasExplicitReferer) {
      final lower = url.toLowerCase();
      for (final entry in _knownHostReferers.entries) {
        if (lower.contains(entry.key)) {
          effective['Referer'] = entry.value;
          guessedReferer = true;
          break;
        }
      }
    }

    if (!effective.keys.any((k) => k.toLowerCase() == 'user-agent')) {
      effective['User-Agent'] = AppHttpClient.defaultUa;
    }

    return (headers: effective, guessedReferer: guessedReferer);
  }

  /// 多媒体海报与封面超清原图提纯引擎 (Ultra HD Clarity Promoter)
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
          .replaceAll(RegExp(r'[?&]imageView2/[^&#]*', caseSensitive: false), '')
          .replaceAll(RegExp(r'[?&]imageMogr2/[^&#]*', caseSensitive: false), '')
          .replaceAll(RegExp(r'[?&]x-oss-process=[^&#]*', caseSensitive: false), '')
          .replaceAll(RegExp(r'[?&]x-cos-process=[^&#]*', caseSensitive: false), '')
          .replaceAll('?&', '?')
          .replaceAll(RegExp(r'[?&]$'), '');
    }

    // 7. 常见影视 CMS 缩略图模式提纯
    url = url
        .replaceAll(RegExp(r'(?:_thumb|_small)(?=\.(?:jpg|jpeg|png|webp))', caseSensitive: false), '')
        .replaceAll(RegExp(r'(?:[-_]\d{2,4}x\d{2,4})(?=\.(?:jpg|jpeg|png|webp))', caseSensitive: false), '');

    // 8. 百度图片代理 (gimg*.baidu.com) 解包还原真实图床直链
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

  /// 解析图片防盗链协议 (支持 @Referer= / @Headers={...} / ;{Referer@...})
  static HikerImageUrl parse(String? rawUrl) {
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

    String cleanUrl = trimmed;
    final headers = <String, String>{};

    final semiBraceIdx = trimmed.indexOf(';{');
    if (semiBraceIdx != -1 && trimmed.endsWith('}')) {
      cleanUrl = trimmed.substring(0, semiBraceIdx).trim();
      _parseBraceHeaders(trimmed.substring(semiBraceIdx + 2, trimmed.length - 1).trim(), headers);
    } else {
      final match = _atHeaderStartRegex.firstMatch(trimmed);
      if (match != null) {
        cleanUrl = trimmed.substring(0, match.start).trim();
        _parseAtHeaders(trimmed.substring(match.start + 1).trim(), headers);
      }
    }

    if (cleanUrl.startsWith('//')) {
      cleanUrl = 'https:$cleanUrl';
    }

    final hasUa = headers.keys.any((k) => k.toLowerCase() == 'user-agent');
    if (!hasUa && cleanUrl.startsWith('http')) {
      headers['User-Agent'] = AppHttpClient.defaultUa;
    }

    return HikerImageUrl(url: cleanUrl, headers: headers.isNotEmpty ? headers : null);
  }

  static void _parseBraceHeaders(String braceContent, Map<String, String> headers) {
    if (braceContent.startsWith('"') || braceContent.startsWith("'")) {
      try {
        final decoded = jsonDecode('{$braceContent}');
        if (decoded is Map) {
          decoded.forEach((k, v) {
            if (v != null && v.toString().isNotEmpty) headers[k.toString()] = v.toString();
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

  static void _parseAtHeaders(String headerStr, Map<String, String> headers) {
    if (headerStr.toLowerCase().startsWith('headers=')) {
      try {
        final decoded = jsonDecode(headerStr.substring(8));
        if (decoded is Map) {
          decoded.forEach((k, v) {
            if (v != null && v.toString().isNotEmpty) headers[k.toString()] = v.toString();
          });
        }
      } catch (_) {}
      return;
    }
    for (final pair in headerStr.split(_atHeaderSplitRegex)) {
      final eqIdx = pair.indexOf('=');
      if (eqIdx > 0) {
        final k = pair.substring(0, eqIdx).trim();
        final v = pair.substring(eqIdx + 1).trim();
        if (k.isNotEmpty && v.isNotEmpty) headers[k] = v;
      }
    }
  }
}
