import 'dart:convert';
import 'package:dio/dio.dart';
import '../engine/python/tvbox_spider_adapter.dart';
import 'dsl_resource_source_store.dart';
import 'netdisk_share_resolver.dart';
import 'toolkit_models.dart';

/// TVBox `parses` 官解直链与网页嗅探协同解析器（负责将 `parse: 1` 播放载体转换为可播直链或 WebView 嗅探目标）
class TvBoxParseResolver {
  TvBoxParseResolver._();

  static final RegExp _directMediaExt = RegExp(
    r'\.(?:m3u8|mp4|flv|mkv|avi|ts|mp3|m4a|aac|flac)(?:$|[?#])',
    caseSensitive: false,
  );

  static bool needsParse(dynamic rawOut) {
    if (rawOut is! Map) return false;
    final p = rawOut['parse'];
    final flagged = p == 1 || p == '1' || p == true;
    if (!flagged) return false;
    final url = '${rawOut['url'] ?? ''}'.trim();
    if (!url.startsWith('http://') && !url.startsWith('https://')) return false;
    return !_directMediaExt.hasMatch(url);
  }

  static Future<dynamic> finalizeIfPlayStage(
    String stage,
    dynamic rawOut, {
    required ToolkitResourceEntry entry,
    required Dio dio,
    CancelToken? cancelToken,
    String flag = '',
  }) async {
    if (stage != 'play') return rawOut;
    return finalizePlayOutput(rawOut, entry: entry, dio: dio, cancelToken: cancelToken, flag: flag);
  }

  static Future<dynamic> finalizePlayOutput(
    dynamic rawOut, {
    required ToolkitResourceEntry entry,
    required Dio dio,
    CancelToken? cancelToken,
    String flag = '',
  }) async {
    dynamic normalizedInput = rawOut;
    if (rawOut is Map &&
        ((rawOut['ok'] == true && rawOut.containsKey('data')) ||
            rawOut['url'] is List ||
            '${rawOut['url'] ?? ''}'.trim().toLowerCase().startsWith('toast://'))) {
      final norm = TvBoxSpiderAdapter.normalizePlayerContent(rawOut);
      normalizedInput = {
        ...rawOut,
        ...norm,
        if ('${norm['header'] ?? ''}'.trim().isEmpty && rawOut['header'] != null)
          'header': rawOut['header'],
      };
    }
    final shareOut = await NetdiskShareResolver.resolveIfShareResult(
      normalizedInput,
      dio,
      cancelToken: cancelToken,
    );
    if (!needsParse(shareOut)) return shareOut;

    final map = Map<String, dynamic>.from(shareOut as Map);
    final targetUrl = '${map['url'] ?? ''}'.trim();
    final effectiveFlag = (flag.trim().isNotEmpty ? flag : '${map['flag'] ?? ''}').trim();
    final allParses = await DslResourceSourceStore.loadAll(kindFilter: 'tvbox_parses');
    if (allParses.isEmpty) return shareOut;

    final orderedGroups = [
      ...allParses.where((e) => entry.group.isNotEmpty && e.group == entry.group),
      ...allParses.where((e) => entry.group.isEmpty || e.group != entry.group),
    ];

    final allRows = <Map<String, dynamic>>[];
    for (final grp in orderedGroups) {
      allRows.addAll(grp.cachedChannels);
    }
    if (allRows.isEmpty) return shareOut;

    final jsonParsers = _selectMatchingParsers(allRows, type: 1, flag: effectiveFlag);
    for (final jp in jsonParsers.take(5)) {
      if (cancelToken?.isCancelled == true) break;
      final resolved = await _tryJsonParser(jp, targetUrl, dio, cancelToken: cancelToken);
      if (resolved != null) {
        return {
          ...map,
          ...resolved,
          'parse': 0,
        };
      }
    }

    final webParsers = _selectMatchingParsers(allRows, type: 0, flag: effectiveFlag);
    if (webParsers.isNotEmpty) {
      final candidates = webParsers
          .take(5)
          .map((wp) => buildParseRequestUrl('${wp['url'] ?? ''}', targetUrl))
          .where((u) => u.isNotEmpty)
          .toList();
      if (candidates.isNotEmpty) {
        return {
          ...map,
          'parse': 1,
          'parseUrl': candidates.first,
          'webSniffCandidates': candidates,
        };
      }
    }
    return shareOut;
  }

  static String buildParseRequestUrl(String parserBase, String targetUrl) {
    final base = parserBase.trim();
    if (base.isEmpty || targetUrl.isEmpty) return '';
    final encoded = Uri.encodeComponent(targetUrl);
    if (base.endsWith('=') || base.endsWith('/') || base.endsWith('?')) {
      return '$base$encoded';
    }
    if (base.contains('?')) return '$base&url=$encoded';
    return '$base?url=$encoded';
  }

  static List<Map<String, dynamic>> _selectMatchingParsers(
    List<Map<String, dynamic>> rows, {
    required int type,
    required String flag,
  }) {
    final byType = rows.where((r) => (int.tryParse('${r['type'] ?? 0}') ?? 0) == type).toList();
    if (flag.isEmpty) return byType;
    final normFlag = flag.toLowerCase();
    final matched = <Map<String, dynamic>>[];
    final fallback = <Map<String, dynamic>>[];
    for (final row in byType) {
      final ext = row['ext'];
      final flagList = (ext is Map && ext['flag'] is List)
          ? (ext['flag'] as List).map((e) => '$e'.trim().toLowerCase()).where((s) => s.isNotEmpty).toList()
          : const <String>[];
      if (flagList.isEmpty || flagList.any((f) => normFlag.contains(f) || f.contains(normFlag))) {
        matched.add(row);
      } else {
        fallback.add(row);
      }
    }
    return matched.isNotEmpty ? matched : fallback;
  }

  static Future<Map<String, dynamic>?> _tryJsonParser(
    Map<String, dynamic> parser,
    String targetUrl,
    Dio dio, {
    CancelToken? cancelToken,
  }) async {
    final reqUrl = buildParseRequestUrl('${parser['url'] ?? ''}', targetUrl);
    if (reqUrl.isEmpty) return null;
    try {
      final resp = await dio.get<dynamic>(
        reqUrl,
        cancelToken: cancelToken,
        options: Options(
          receiveTimeout: const Duration(seconds: 4),
          sendTimeout: const Duration(seconds: 4),
          validateStatus: (_) => true,
        ),
      );
      if ((resp.statusCode ?? 200) >= 400) return null;
      final body = resp.data is String ? jsonDecode(resp.data as String) : resp.data;
      if (body is! Map) return null;
      final inner = body['data'] is Map ? body['data'] as Map : body;
      final resolvedUrl = '${inner['url'] ?? body['url'] ?? ''}'.trim();
      if ((!resolvedUrl.startsWith('http://') && !resolvedUrl.startsWith('https://')) || resolvedUrl == targetUrl) {
        return null;
      }
      final header = inner['header'] ?? body['header'] ?? inner['headers'] ?? body['headers'];
      return {
        'url': resolvedUrl,
        if (header is Map && header.isNotEmpty) 'header': Map<String, dynamic>.from(header),
        'parsedBy': '${parser['name'] ?? 'JSON解析'}',
      };
    } catch (_) {
      return null;
    }
  }
}
