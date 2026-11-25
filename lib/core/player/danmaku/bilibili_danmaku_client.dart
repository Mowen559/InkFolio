import 'dart:convert';
import 'dart:io' as io;
import 'package:archive/archive.dart' as arc;
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import '../../network/http_client.dart';
import '../danmaku_service.dart';
import 'danmaku_matcher_utils.dart';

/// B站公开视频检索与免鉴权 XML 弹幕客户端 (WBI 签名 + BV直通 + Deflate/Gzip 自动解压)
class BilibiliDanmakuClient {
  static final BilibiliDanmakuClient instance = BilibiliDanmakuClient._();
  BilibiliDanmakuClient._();

  static const List<int> _mixinKeyEncTab = [
    46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35, 27, 43, 5, 49,
    33, 9, 42, 19, 29, 28, 14, 39, 12, 38, 41, 13, 37, 48, 7, 16, 24, 55, 40,
    61, 26, 17, 0, 1, 60, 51, 30, 4, 22, 25, 54, 21, 56, 59, 6, 63, 57, 62, 11,
    36, 20, 34, 44, 52,
  ];

  static const Map<String, String> _biliHeaders = {
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36',
    'Referer': 'https://www.bilibili.com/',
  };

  String? _cachedMixinKey;
  int _mixinKeyExpiryMs = 0;

  /// 根据 imgKey + subKey 计算 32 位 WBI mixinKey
  static String buildMixinKey(String orig) {
    if (orig.length < 64) return '';
    final buf = StringBuffer();
    for (final idx in _mixinKeyEncTab) {
      buf.write(orig[idx]);
    }
    final raw = buf.toString();
    return raw.length >= 32 ? raw.substring(0, 32) : raw;
  }

  /// 生成 B 站 WBI 签名查询串
  static String signWbiQuery(Map<String, String> params, String mixinKey, {int? wtsOverride}) {
    final currTime = wtsOverride ?? (DateTime.now().millisecondsSinceEpoch ~/ 1000);
    final merged = <String, String>{...params, 'wts': '$currTime'};
    final keys = merged.keys.toList()..sort();
    final parts = <String>[];
    for (final k in keys) {
      final v = (merged[k] ?? '').replaceAll(RegExp(r"[!'()*]"), '');
      parts.add('${Uri.encodeQueryComponent(k)}=${Uri.encodeQueryComponent(v)}');
    }
    final queryStr = parts.join('&');
    final wRid = md5.convert(utf8.encode('$queryStr$mixinKey')).toString();
    return '$queryStr&w_rid=$wRid';
  }

  Future<String> _getWbiMixinKey() async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_cachedMixinKey != null && _cachedMixinKey!.isNotEmpty && now < _mixinKeyExpiryMs) {
      return _cachedMixinKey!;
    }
    try {
      final text = await AppHttpClient.instance.fetchText(
        'https://api.bilibili.com/x/web-interface/nav',
        headers: _biliHeaders,
        timeoutMs: 3500,
        silent: true,
      );
      if (text.isEmpty) return _cachedMixinKey ?? '';
      final decoded = jsonDecode(text);
      final dataMap = decoded is Map ? decoded['data'] : null;
      final wbiImg = dataMap is Map ? dataMap['wbi_img'] : null;
      if (wbiImg is Map) {
        final imgUrl = wbiImg['img_url']?.toString() ?? '';
        final subUrl = wbiImg['sub_url']?.toString() ?? '';
        final imgKey = _extractFileStem(imgUrl);
        final subKey = _extractFileStem(subUrl);
        if (imgKey.isNotEmpty && subKey.isNotEmpty) {
          _cachedMixinKey = buildMixinKey('$imgKey$subKey');
          _mixinKeyExpiryMs = now + const Duration(hours: 4).inMilliseconds;
          return _cachedMixinKey!;
        }
      }
    } catch (_) {}
    return _cachedMixinKey ?? '';
  }

  String _extractFileStem(String url) {
    final slash = url.lastIndexOf('/');
    final dot = url.lastIndexOf('.');
    if (slash < 0 || dot <= slash) return '';
    return url.substring(slash + 1, dot);
  }

  /// 搜索 B 站公开视频（支持直接输入 BV 号或 B 站链接直通解析）
  Future<List<Map<String, String>>> searchVideos(String keyword) async {
    final cleanKw = keyword.trim();
    if (cleanKw.isEmpty) return const [];

    final bvMatch = RegExp(r'BV[a-zA-Z0-9]{10}', caseSensitive: false).firstMatch(cleanKw);
    if (bvMatch != null) {
      final bvid = bvMatch.group(0)!;
      try {
        final text = await AppHttpClient.instance.fetchText(
          'https://api.bilibili.com/x/web-interface/view?bvid=${Uri.encodeQueryComponent(bvid)}',
          headers: _biliHeaders,
          timeoutMs: 4000,
          silent: true,
        );
        if (text.isNotEmpty) {
          final json = jsonDecode(text);
          if (json is Map && json['code'] == 0 && json['data'] is Map) {
            final d = json['data'] as Map;
            return [
              {
                'bvid': d['bvid']?.toString() ?? bvid,
                'title': (d['title']?.toString() ?? '').replaceAll(RegExp(r'<[^>]+>'), ''),
                'author': d['owner']?['name']?.toString() ?? 'B站UP主',
              },
            ];
          }
        }
      } catch (_) {}
    }

    try {
      final mixinKey = await _getWbiMixinKey();
      final searchUrl = mixinKey.isNotEmpty
          ? 'https://api.bilibili.com/x/web-interface/wbi/search/type?${signWbiQuery({'keyword': cleanKw, 'search_type': 'video'}, mixinKey)}'
          : 'https://api.bilibili.com/x/web-interface/search/type?search_type=video&keyword=${Uri.encodeQueryComponent(cleanKw)}';
      final text = await AppHttpClient.instance.fetchText(
        searchUrl,
        headers: _biliHeaders,
        timeoutMs: 4000,
        silent: true,
      );
      if (text.isEmpty || text.trimLeft().startsWith('<')) return const [];
      final json = jsonDecode(text);
      final dataMap = json is Map ? json['data'] : null;
      final list = dataMap is Map ? dataMap['result'] : null;
      if (list is! List) return const [];
      return list.whereType<Map>().take(8).map((item) {
        return <String, String>{
          'bvid': item['bvid']?.toString() ?? '',
          'title': (item['title']?.toString() ?? '').replaceAll(RegExp(r'<[^>]+>'), ''),
          'author': item['author']?.toString() ?? '',
        };
      }).where((e) => (e['bvid'] ?? '').isNotEmpty).toList();
    } catch (_) {
      return const [];
    }
  }

  /// 获取单个 B 站视频分 P 列表
  Future<List<({int cid, int page, String part})>> fetchEpisodes(String bvid) async {
    final cleanBvid = bvid.trim().replaceFirst(RegExp(r'^https?://www\.bilibili\.com/video/', caseSensitive: false), '').split(RegExp(r'[/?#]')).first;
    if (cleanBvid.isEmpty) return const [];
    try {
      final text = await AppHttpClient.instance.fetchText(
        'https://api.bilibili.com/x/player/pagelist?bvid=${Uri.encodeQueryComponent(cleanBvid)}',
        headers: _biliHeaders,
        timeoutMs: 3500,
        silent: true,
      );
      if (text.isEmpty) return const [];
      final json = jsonDecode(text);
      if (json is! Map || json['code'] != 0 || json['data'] is! List) return const [];
      return (json['data'] as List).whereType<Map>().map((p) {
        final page = (p['page'] is num) ? (p['page'] as num).toInt() : 1;
        return (
          cid: (p['cid'] is num) ? (p['cid'] as num).toInt() : 0,
          page: page,
          part: (p['part']?.toString().trim().isNotEmpty ?? false) ? p['part'].toString().trim() : '第 $page P',
        );
      }).where((e) => e.cid > 0).toList();
    } catch (_) {
      return const [];
    }
  }

  /// 按 cid 拉取 B 站公开 XML 弹幕并自动兼容 raw-deflate / zlib / gzip / UTF-8
  Future<List<DanmakuItem>> fetchCommentsByCid(int cid) async {
    if (cid <= 0) return const [];
    try {
      final resp = await AppHttpClient.instance.dio.get<List<int>>(
        'https://comment.bilibili.com/$cid.xml',
        options: Options(
          headers: {..._biliHeaders, 'Accept-Encoding': 'deflate, gzip'},
          responseType: ResponseType.bytes,
          sendTimeout: const Duration(seconds: 4),
          receiveTimeout: const Duration(seconds: 5),
        ),
      );
      final bytes = resp.data;
      if (bytes == null || bytes.isEmpty) return const [];
      final xmlText = decodeXmlBytes(bytes);
      if (xmlText.isEmpty) return const [];
      final items = DanmakuItem.parseXmlDanmaku(xmlText);
      items.sort((a, b) => a.time.compareTo(b.time));
      return items;
    } catch (_) {
      return const [];
    }
  }

  /// 自动识别并解码 UTF-8 / Gzip / Zlib / Raw-Deflate 弹幕 XML 字节流
  static String decodeXmlBytes(List<int> bytes) {
    if (bytes.isEmpty) return '';
    try {
      final plain = utf8.decode(bytes, allowMalformed: true);
      if (plain.contains('<i') || plain.contains('<d ')) return plain;
    } catch (_) {}
    try {
      if (bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b) {
        return utf8.decode(io.gzip.decode(bytes), allowMalformed: true);
      }
    } catch (_) {}
    try {
      return utf8.decode(io.ZLibDecoder(raw: true).convert(bytes), allowMalformed: true);
    } catch (_) {}
    try {
      return utf8.decode(arc.Inflate(bytes).getBytes(), allowMalformed: true);
    } catch (_) {}
    try {
      return utf8.decode(io.zlib.decode(bytes), allowMalformed: true);
    } catch (_) {
      return '';
    }
  }

  /// 按剧名与集数自动匹配 B 站最佳分集并返回弹幕
  Future<({DanmakuEpisodeCandidate candidate, List<DanmakuItem> items})?> autoMatch({
    required String seriesTitle,
    String episodeTitle = '',
  }) async {
    final candidates = DanmakuMatcherUtils.buildSearchCandidates(seriesTitle, fallbackTitle: episodeTitle);
    if (candidates.isEmpty) return null;
    final kw = candidates.first;
    final epNum = DanmakuMatcherUtils.extractEpisodeNumber(episodeTitle);
    final query = epNum != null ? '$kw 第$epNum集' : kw;

    var videos = await searchVideos(query);
    if (videos.isEmpty && query != kw) {
      videos = await searchVideos(kw);
    }
    if (videos.isEmpty) return null;

    for (final v in videos.take(4)) {
      final bvid = v['bvid'] ?? '';
      final vTitle = v['title'] ?? kw;
      final pages = await fetchEpisodes(bvid);
      if (pages.isEmpty) continue;

      ({int cid, int page, String part})? chosen;
      if (epNum != null) {
        for (final p in pages) {
          if (DanmakuMatcherUtils.extractEpisodeNumber(p.part) == epNum || p.page == epNum) {
            chosen = p;
            break;
          }
        }
        if (chosen == null && pages.length == 1 && DanmakuMatcherUtils.extractEpisodeNumber(vTitle) == epNum) {
          chosen = pages.first;
        }
      } else {
        chosen = pages.first;
      }

      if (chosen != null) {
        final items = await fetchCommentsByCid(chosen.cid);
        if (items.isNotEmpty) {
          return (
            candidate: DanmakuEpisodeCandidate(
              source: 'bilibili',
              sourceLabel: 'B站公开弹幕',
              episodeId: chosen.cid,
              animeTitle: vTitle,
              episodeTitle: chosen.part,
              bvid: bvid,
            ),
            items: items,
          );
        }
      }
    }
    return null;
  }

  /// 为手动搜索面板检索 B 站可选分集候选列表
  Future<List<DanmakuEpisodeCandidate>> searchCandidatesForUi(String keyword) async {
    final videos = await searchVideos(keyword);
    final results = <DanmakuEpisodeCandidate>[];
    for (final v in videos.take(5)) {
      final bvid = v['bvid'] ?? '';
      final title = v['title'] ?? '';
      final pages = await fetchEpisodes(bvid);
      for (final p in pages.take(12)) {
        results.add(DanmakuEpisodeCandidate(
          source: 'bilibili',
          sourceLabel: 'B站弹幕',
          episodeId: p.cid,
          animeTitle: title,
          episodeTitle: p.part,
          bvid: bvid,
        ));
      }
    }
    return results;
  }
}
