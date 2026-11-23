import 'dart:convert';
import 'package:flutter/material.dart';
import '../network/http_client.dart';

/// 弹幕实体数据模型
class DanmakuItem {
  final double time; // 弹幕出现时间 (秒)
  final int mode;    // 1: 滚动, 4: 底部, 5: 顶部
  final Color color; // 弹幕颜色
  final String text; // 弹幕文本

  const DanmakuItem({
    required this.time,
    required this.mode,
    required this.color,
    required this.text,
  });

  factory DanmakuItem.fromDdpList(List<dynamic> list) {
    // 弹弹play 格式: [time, mode, colorInt, author, text]
    final time = (list.isNotEmpty && list[0] is num) ? (list[0] as num).toDouble() : 0.0;
    final mode = (list.length > 1 && list[1] is num) ? (list[1] as num).toInt() : 1;
    final colorVal = (list.length > 2 && list[2] is num) ? (list[2] as num).toInt() : 0xFFFFFF;
    final text = list.length > 4 ? list[4].toString() : (list.length > 1 ? list.last.toString() : '');

    return DanmakuItem(
      time: time,
      mode: mode,
      color: Color(0xFF000000 | colorVal),
      text: text,
    );
  }

  /// 解析海阔 / B站标准 XML 弹幕格式
  /// 格式如: `<d p="12.345,1,25,16777215,...">弹幕内容</d>`
  static List<DanmakuItem> parseXmlDanmaku(String xmlText) {
    if (xmlText.isEmpty || !xmlText.contains('<d')) return const [];
    final items = <DanmakuItem>[];
    final pattern = RegExp(r'<d\s+p="([^"]+)">([^<]*)</d>', caseSensitive: false);
    for (final match in pattern.allMatches(xmlText)) {
      final pStr = match.group(1);
      final text = match.group(2)?.trim() ?? '';
      if (pStr == null || text.isEmpty) continue;

      final parts = pStr.split(',');
      final time = parts.isNotEmpty ? (double.tryParse(parts[0]) ?? 0.0) : 0.0;
      final mode = parts.length > 1 ? (int.tryParse(parts[1]) ?? 1) : 1;
      final colorVal = parts.length > 3 ? (int.tryParse(parts[3]) ?? 0xFFFFFF) : 0xFFFFFF;

      items.add(DanmakuItem(
        time: time,
        mode: mode,
        color: Color(0xFF000000 | colorVal),
        text: text,
      ));
    }
    return items;
  }
}

/// 弹弹play (DDP) 弹幕双擎网关与免鉴权镜像调度中枢
///
/// 遵循规范 6.3：
/// 1. Weeblify 免鉴权镜像优先 + 官方通道热备；
/// 2. 遭遇 HTTP 429 限流时，自动触发 60 秒熔断全量由镜像接管；
/// 弹弹play (DDP) 弹幕双擎网关与免鉴权镜像调度中枢
///
/// 遵循规范 6.3：
/// 1. Weeblify 免鉴权镜像优先 + 官方通道热备 (https://api.danmaku.weeblify.app/ddp/v1)；
/// 2. 遭遇 HTTP 429 限流时，自动触发 60 秒熔断全量由镜像接管；
/// 3. 脱机自治：静默容错，无网络或匹配失败时静默降级，不抛出任何中断性报错或污染日志。
class DanmakuService {
  static final DanmakuService instance = DanmakuService._init();

  DanmakuService._init();

  // 镜像源网关与官方直连源
  static const String _weeblifyGatewayOrigin = 'https://api.danmaku.weeblify.app';
  static const String _officialHost = 'https://api.dandanplay.net/api/v2';

  // 429 熔断截止时间戳
  int _circuitBreakerUntilMs = 0;

  bool get isCircuitBreakerActive =>
      DateTime.now().millisecondsSinceEpoch < _circuitBreakerUntilMs;

  /// 清洗片名用于弹幕智能匹配
  String cleanSearchTitle(String title) {
    if (title.isEmpty) return '';
    var s = title
        .replaceAll(RegExp(r'\.(mp4|mkv|m3u8|flv|avi|ts|mov|webm)$', caseSensitive: false), '')
        .replaceAll(RegExp(r'[\[\(【].*?[\]\)】]'), ' ')
        .replaceAll(RegExp(r'[\._\-\s]+(19\d{2}|20\d{2})[\._\-\s]*'), ' ');

    // 循环剥离所有音视频编码与分辨率标签
    final tagRegex = RegExp(
      r'[\._\-\s]+(4k|2160p|1080p|720p|540p|hdr|hevc|x264|x265|aac|h264|h265|remux|bluray|bdrip|hdrip|web-dl|webrip)[\._\-\s]*',
      caseSensitive: false,
    );
    while (tagRegex.hasMatch(s)) {
      s = s.replaceAll(tagRegex, ' ');
    }

    return s.replaceAll(RegExp(r'^[\s🎬▶️🍿🎞️📺🔹🔸\-_]+'), '').trim();
  }

  /// 提取集数序号
  int? extractEpisodeIndex(String title) {
    if (title.isEmpty) return null;
    final s = title.trim();

    // 1. "第7集", "第 07 话", "第08期"
    final m1 = RegExp(r'第\s*(\d{1,4})\s*[集话期]').firstMatch(s);
    if (m1 != null) return int.tryParse(m1.group(1) ?? '');

    // 2. "EP07", "E7", "ep.07"
    final m2 = RegExp(r'(?:^|[\[\(\s_\-\.])(?:EP|E|ep)\.?\s*(\d{1,4})', caseSensitive: false).firstMatch(s);
    if (m2 != null) return int.tryParse(m2.group(1) ?? '');

    // 3. 纯数字
    if (RegExp(r'^\d{1,4}$').hasMatch(s)) return int.tryParse(s);

    return null;
  }

  /// 依据片名与集数智能拉取弹幕列表 (双擎网关 + 自动熔断)
  Future<List<DanmakuItem>> fetchDanmaku({
    required String seriesTitle,
    String episodeTitle = '',
  }) async {
    final cleanTitle = cleanSearchTitle(seriesTitle);
    if (cleanTitle.isEmpty) return [];

    try {
      // 1. 匹配弹幕库对应的 episodeId
      final episodeId = await _matchEpisodeId(cleanTitle, episodeTitle);
      if (episodeId == null) return [];

      // 2. 拉取弹幕详情列表
      return await _fetchComments(episodeId);
    } catch (_) {
      // 非关键链路静默降级，绝不抛出任何未捕获异常
      return [];
    }
  }

  /// 构建双擎请求 URL (同构对接 Weeblify 公共镜像网关)
  String _buildRequestUrl({
    required bool isWeeblify,
    required String apiPath,
    required Map<String, String> query,
  }) {
    final searchParams = query.entries
        .where((e) => e.value.isNotEmpty)
        .map((e) => '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}')
        .join('&');
    final normalizedPath = apiPath.startsWith('/') ? apiPath : '/$apiPath';
    final fullTargetPath = searchParams.isNotEmpty ? '$normalizedPath?$searchParams' : normalizedPath;

    if (isWeeblify) {
      // 通过公共镜像网关免签代理：https://api.danmaku.weeblify.app/ddp/v1?path=...
      final ddpPath = '/api/v2$fullTargetPath';
      return '$_weeblifyGatewayOrigin/ddp/v1?path=${Uri.encodeComponent(ddpPath)}';
    } else {
      // 官方通道热备
      return '$_officialHost$fullTargetPath';
    }
  }

  /// 双擎搜索匹配 episodeId
  Future<int?> _matchEpisodeId(String title, String epTitle) async {
    final epIndex = extractEpisodeIndex(epTitle) ?? 1;

    // 优先尝试 Weeblify 免鉴权镜像，熔断期间禁止调用官方直连
    final modes = isCircuitBreakerActive ? [true] : [true, false];

    for (final isWeeblify in modes) {
      try {
        final url = _buildRequestUrl(
          isWeeblify: isWeeblify,
          apiPath: '/search/episodes',
          query: {'anime': title},
        );

        final jsonText = await AppHttpClient.instance.fetchText(
          url,
          timeoutMs: 4000,
          silent: true,
        );
        if (jsonText.isEmpty) continue;

        final dynamic data = jsonDecode(jsonText);
        if (data is Map && data['animes'] is List && (data['animes'] as List).isNotEmpty) {
          final firstAnime = (data['animes'] as List).first as Map;
          final episodes = firstAnime['episodes'] as List?;
          if (episodes != null && episodes.isNotEmpty) {
            // 匹配集数
            for (final ep in episodes) {
              if (ep is Map) {
                final epTitleStr = ep['episodeTitle']?.toString() ?? '';
                final idx = extractEpisodeIndex(epTitleStr);
                if (idx == epIndex) {
                  return ep['episodeId'] as int?;
                }
              }
            }
            // 默认返回第一集
            return (episodes.first as Map)['episodeId'] as int?;
          }
        }
      } catch (e) {
        if (e.toString().contains('429')) {
          // 触发 60 秒熔断
          _circuitBreakerUntilMs = DateTime.now().millisecondsSinceEpoch + 60000;
        }
      }
    }

    return null;
  }

  /// 双擎拉取弹幕评论数据
  Future<List<DanmakuItem>> _fetchComments(int episodeId) async {
    final modes = isCircuitBreakerActive ? [true] : [true, false];

    for (final isWeeblify in modes) {
      try {
        final url = _buildRequestUrl(
          isWeeblify: isWeeblify,
          apiPath: '/comment/$episodeId',
          query: {'withRelated': 'true'},
        );

        final jsonText = await AppHttpClient.instance.fetchText(
          url,
          timeoutMs: 5000,
          silent: true,
        );
        if (jsonText.isEmpty) continue;

        final dynamic data = jsonDecode(jsonText);
        if (data is Map && data['comments'] is List) {
          final comments = data['comments'] as List;
          final result = <DanmakuItem>[];
          for (final c in comments) {
            if (c is Map && c['p'] != null && c['m'] != null) {
              final pParts = c['p'].toString().split(',');
              final time = double.tryParse(pParts.isNotEmpty ? pParts[0] : '0') ?? 0.0;
              final mode = int.tryParse(pParts.length > 1 ? pParts[1] : '1') ?? 1;
              final colorVal = int.tryParse(pParts.length > 2 ? pParts[2] : '16777215') ?? 16777215;
              final text = c['m'].toString();

              result.add(DanmakuItem(
                time: time,
                mode: mode,
                color: Color(0xFF000000 | colorVal),
                text: text,
              ));
            }
          }
          result.sort((a, b) => a.time.compareTo(b.time));
          return result;
        }
      } catch (e) {
        if (e.toString().contains('429')) {
          _circuitBreakerUntilMs = DateTime.now().millisecondsSinceEpoch + 60000;
        }
      }
    }

    return [];
  }
}
