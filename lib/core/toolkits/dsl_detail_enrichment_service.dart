import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import '../../presentation/pages/detail/detail_batch_download_sheet.dart';
import '../database/app_database.dart';
import '../dsl/dsl_action_executor.dart';
import '../dsl/dsl_expression_and_extractors.dart';
import 'tmdb_toolkit_service.dart';

/// 影客 / DeepApp 详情页增强中枢：多线收敛、TMDB 刮削补全（直播防误判）与批量离线下载适配
class DslDetailEnrichmentService {
  DslDetailEnrichmentService._();

  static String _bindingKey(String seed) {
    final digest = md5.convert(utf8.encode(seed.trim())).toString().substring(0, 16);
    return 'dsl_tmdb_bind_v1_$digest';
  }

  static String buildDetailBindingSeed(Map<String, dynamic> detail) {
    final sourceId = '${detail['sourceId'] ?? ''}'.trim();
    final idOrUrl = '${detail['detailUrl'] ?? detail['id'] ?? detail['title'] ?? ''}'.trim();
    return '$sourceId|$idOrUrl';
  }

  /// 判定当前详情是否为直播频道（禁止被 TMDB 电影/剧集误刮削）
  static bool isLiveEntry(
    Map<String, dynamic> detail, {
    String? sourceType,
    String? badge,
  }) {
    final st = (sourceType ?? '${detail['sourceType'] ?? ''}').trim().toLowerCase();
    if (st == 'live_playlist') return true;
    final hints = '${detail['typeName'] ?? detail['type_name'] ?? ''} ${badge ?? detail['badge'] ?? ''}';
    if (hints.contains('直播')) return true;
    final pls = detail['playlists'];
    if (pls is List && pls.length == 1 && pls.first is Map) {
      final eps = (pls.first as Map)['episodes'];
      if (eps is List && eps.length == 1 && eps.first is Map) {
        final epName = '${(eps.first as Map)['name'] ?? ''}'.trim();
        if (epName == '直播') return true;
      }
    }
    return false;
  }

  /// 将多条剧集线路收敛为统一高清直连列表，同时保留 `rawPlaylists` 供 UI 一键切换原线
  static Map<String, dynamic> convergeDetailPlaylists(
    Map<String, dynamic> detail, {
    bool enable = true,
  }) {
    final raw = detail['playlists'];
    if (!enable || raw is! List || raw.length <= 1) return detail;
    final list = raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    if (list.length <= 1) return detail;
    final unified = DslExpressionAndExtractors.mergePlaylistsToUnified(list);
    if (unified.isEmpty) return detail;
    return {
      ...detail,
      'rawPlaylists': list,
      'playlists': unified,
      'converged': true,
    };
  }

  static Future<void> saveManualTmdbBinding(String seed, Map<String, dynamic> picked) async {
    final tmdbId = '${picked['tmdbId'] ?? picked['id'] ?? ''}'.trim();
    if (seed.trim().isEmpty || tmdbId.isEmpty) return;
    final payload = {
      'tmdbId': tmdbId,
      'mediaType': '${picked['mediaType'] ?? 'movie'}',
      'title': '${picked['title'] ?? ''}',
      'cover': '${picked['cover'] ?? ''}',
      'backdrop': '${picked['backdrop'] ?? ''}',
      'year': '${picked['year'] ?? ''}',
      'rating': '${picked['rating'] ?? ''}',
      'description': '${picked['description'] ?? ''}',
    };
    await AppDatabase.instance.putVar(_bindingKey(seed), jsonEncode(payload));
  }

  static Future<Map<String, dynamic>?> loadManualTmdbBinding(String seed) async {
    if (seed.trim().isEmpty) return null;
    try {
      final raw = await AppDatabase.instance.getVar(_bindingKey(seed));
      if (raw == null || raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } catch (_) {
      return null;
    }
  }

  /// 使用 TMDB 元数据对详情进行非破坏性增强（绝不覆盖选集与源站标识）
  static Future<Map<String, dynamic>> enrichDetailWithTmdb(
    Dio dio,
    Map<String, dynamic> detail, {
    String? sourceType,
    String? badge,
    CancelToken? cancelToken,
  }) async {
    if (isLiveEntry(detail, sourceType: sourceType, badge: badge)) {
      return {...detail, 'tmdbSkippedLive': true};
    }
    final cfg = await TmdbToolkitService.loadConfig();
    if (!cfg.isConfigured) return detail;

    final seed = buildDetailBindingSeed(detail);
    final manual = await loadManualTmdbBinding(seed);
    var tmdbId = '${manual?['tmdbId'] ?? ''}'.trim();
    var mediaType = '${manual?['mediaType'] ?? detail['mediaType'] ?? ''}'.trim();

    if (tmdbId.isEmpty) {
      final title = '${detail['title'] ?? ''}'.trim();
      if (title.isEmpty) return detail;
      final year = int.tryParse('${detail['year'] ?? ''}'.trim());
      final scraped = await TmdbToolkitService.scrapeFilename(
        dio,
        title,
        overrideMediaType: mediaType.isEmpty ? 'multi' : mediaType,
        overrideYear: year,
        cancelToken: cancelToken,
      );
      final matched = scraped['matched'];
      if (matched is! Map) return detail;
      tmdbId = '${matched['tmdbId'] ?? matched['id'] ?? ''}'.trim();
      mediaType = '${matched['mediaType'] ?? 'movie'}'.trim();
    }
    if (tmdbId.isEmpty) return detail;

    try {
      final tmdb = await TmdbToolkitService.fetchDetail(
        dio,
        tmdbId: tmdbId,
        mediaType: mediaType == 'tv' ? 'tv' : 'movie',
        cancelToken: cancelToken,
      );
      return mergeTmdbIntoDetail(detail, tmdb, preferTmdbCover: manual != null);
    } catch (_) {
      return manual != null ? mergeTmdbIntoDetail(detail, manual, preferTmdbCover: true) : detail;
    }
  }

  static Map<String, dynamic> mergeTmdbIntoDetail(
    Map<String, dynamic> base,
    Map<String, dynamic> tmdb, {
    bool preferTmdbCover = false,
  }) {
    final existingDesc = '${base['description'] ?? ''}'.trim();
    final tmdbDesc = '${tmdb['description'] ?? ''}'.trim();
    final existingCover = '${base['cover'] ?? ''}'.trim();
    final tmdbCover = '${tmdb['cover'] ?? ''}'.trim();
    final tmdbBackdrop = '${tmdb['backdrop'] ?? ''}'.trim();
    final tmdbRating = '${tmdb['rating'] ?? ''}'.trim();
    final tmdbYear = '${tmdb['year'] ?? ''}'.trim();
    final tmdbGenres = '${tmdb['genres'] ?? ''}'.trim();
    final tmdbCast = '${tmdb['cast'] ?? ''}'.trim();

    return {
      ...base,
      'tmdbMatched': true,
      if ('${tmdb['tmdbId'] ?? ''}'.isNotEmpty) 'tmdbId': tmdb['tmdbId'],
      if ('${tmdb['mediaType'] ?? ''}'.isNotEmpty) 'mediaType': tmdb['mediaType'],
      if ((preferTmdbCover || existingCover.isEmpty) && tmdbCover.isNotEmpty) 'cover': tmdbCover,
      if (tmdbCover.isNotEmpty) 'tmdbCover': tmdbCover,
      if (tmdbBackdrop.isNotEmpty) 'backdrop': tmdbBackdrop,
      if (tmdbYear.isNotEmpty && '${base['year'] ?? ''}'.trim().isEmpty) 'year': tmdbYear,
      if (tmdbRating.isNotEmpty && ((double.tryParse('${base['rating'] ?? 0}') ?? 0) <= 0 || preferTmdbCover))
        'rating': tmdbRating,
      if (tmdbGenres.isNotEmpty) 'genres': tmdbGenres,
      if (tmdbCast.isNotEmpty) 'cast': tmdbCast,
      if (tmdbDesc.isNotEmpty && (preferTmdbCover || existingDesc.length < 24)) 'description': tmdbDesc,
    };
  }

  /// 从 DSL `playlists` 或 `rawPlaylists` 提取批量离线下载选集列表
  static List<Map<String, String>> extractDownloadEpisodes(dynamic rawPlaylists) {
    if (rawPlaylists is! List || rawPlaylists.isEmpty) return const [];
    final out = <Map<String, String>>[];
    Map? firstGroup;
    for (final entry in rawPlaylists) {
      if (entry is Map && entry['episodes'] is List && (entry['episodes'] as List).isNotEmpty) {
        firstGroup = entry;
        break;
      }
    }
    if (firstGroup == null) return const [];
    final eps = firstGroup['episodes'] as List;
    for (var i = 0; i < eps.length; i++) {
      final ep = eps[i];
      if (ep is! Map) continue;
      final payload = DslActionExecutor.encodeMultiSourcePayload(ep['urls'], '${ep['url'] ?? ''}');
      if (payload.isEmpty) continue;
      out.add({
        'title': '${ep['name'] ?? '第 ${i + 1} 集'}',
        'url': payload,
      });
    }
    return out;
  }

  static void openBatchDownloadSheet(BuildContext context, Map<String, dynamic> params) {
    final playlists = params['playlists'] ?? params['rawPlaylists'];
    final episodes = extractDownloadEpisodes(playlists);
    DetailBatchDownloadSheet.show(
      context: context,
      episodes: episodes,
      ruleTitle: '${params['ruleTitle'] ?? '影客'}'.trim(),
      seriesTitle: '${params['title'] ?? '未命名影片'}'.trim(),
    );
  }
}
