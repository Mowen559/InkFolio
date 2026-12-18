import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import '../../presentation/pages/detail/detail_batch_download_sheet.dart';
import '../database/app_database.dart';
import '../dsl/dsl_action_executor.dart';
import '../dsl/dsl_expression_and_extractors.dart';
import 'bangumi_toolkit_service.dart';
import 'detail_credits_and_reviews_helper.dart';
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

  /// 使用 TMDB 与 Bangumi 元数据对详情进行非破坏性增强（绝不覆盖选集与源站标识）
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
    var enriched = detail;
    final cfg = await TmdbToolkitService.loadConfig();
    final title = '${detail['title'] ?? ''}'.trim();
    final year = int.tryParse('${detail['year'] ?? ''}'.trim());

    if (cfg.isConfigured) {
      final seed = buildDetailBindingSeed(detail);
      final manual = await loadManualTmdbBinding(seed);
      var tmdbId = '${manual?['tmdbId'] ?? ''}'.trim();
      var mediaType = '${manual?['mediaType'] ?? detail['mediaType'] ?? ''}'.trim();

      if (tmdbId.isEmpty && title.isNotEmpty) {
        try {
          final scraped = await TmdbToolkitService.scrapeFilename(
            dio,
            title,
            overrideMediaType: mediaType.isEmpty ? 'multi' : mediaType,
            overrideYear: year,
            cancelToken: cancelToken,
          );
          final matched = scraped['matched'];
          if (matched is Map) {
            tmdbId = '${matched['tmdbId'] ?? matched['id'] ?? ''}'.trim();
            mediaType = '${matched['mediaType'] ?? 'movie'}'.trim();
          }
        } catch (_) {}
      }
      if (tmdbId.isNotEmpty) {
        try {
          final tmdb = await TmdbToolkitService.fetchDetail(
            dio,
            tmdbId: tmdbId,
            mediaType: mediaType == 'tv' ? 'tv' : 'movie',
            contextTitle: title,
            expectedEpisodeCount: _firstPlaylistEpisodeCount(detail),
            cancelToken: cancelToken,
          );
          enriched = mergeTmdbIntoDetail(detail, tmdb, preferTmdbCover: manual != null);
        } catch (_) {
          if (manual != null) enriched = mergeTmdbIntoDetail(detail, manual, preferTmdbCover: true);
        }
      }
    }

    final hasCast = enriched['castList'] is List && (enriched['castList'] as List).isNotEmpty;
    if (!hasCast && title.isNotEmpty) {
      final bgm = await BangumiToolkitService.fetchEnrichment(dio, title: title, year: year, cancelToken: cancelToken);
      if (bgm.isNotEmpty) enriched = mergeBangumiIntoDetail(enriched, bgm);
    }

    if (enriched['castList'] is! List || (enriched['castList'] as List).isEmpty) {
      final fallbackCast = DetailCreditsAndReviewsHelper.parseSourceCastFallback(enriched);
      if (fallbackCast.isNotEmpty) enriched = {...enriched, 'castList': fallbackCast};
    }
    return enriched;
  }

  /// 将 Bangumi 补充信息合入详情（不覆盖既有选集与高优字段）
  static Map<String, dynamic> mergeBangumiIntoDetail(
    Map<String, dynamic> base,
    Map<String, dynamic> bgm,
  ) {
    final bgmCast = bgm['castList'] is List ? bgm['castList'] as List : const [];
    final bgmTags = bgm['bgmTags'] is List ? bgm['bgmTags'] as List : const [];
    final existingCover = '${base['cover'] ?? ''}'.trim();
    final bgmCover = '${bgm['bgmCover'] ?? ''}'.trim();
    final bgmScore = '${bgm['bgmScore'] ?? ''}'.trim();
    final bgmSummary = '${bgm['bgmSummary'] ?? ''}'.trim();
    final existingDesc = '${base['description'] ?? ''}'.trim();
    return {
      ...base,
      if (bgm['bgmId'] != null) 'bgmId': bgm['bgmId'],
      if (bgmScore.isNotEmpty) 'bgmScore': bgmScore,
      if (bgmScore.isNotEmpty && (double.tryParse('${base['rating'] ?? 0}') ?? 0) <= 0) 'rating': bgmScore,
      if (bgmTags.isNotEmpty) 'bgmTags': bgmTags,
      if (existingCover.isEmpty && bgmCover.isNotEmpty) 'cover': bgmCover,
      if (existingDesc.length < 24 && bgmSummary.isNotEmpty) 'description': bgmSummary,
      if (bgmCast.isNotEmpty && (base['castList'] is! List || (base['castList'] as List).isEmpty)) 'castList': bgmCast,
    };
  }

  static int? _firstPlaylistEpisodeCount(Map<String, dynamic> detail) {
    final pls = detail['playlists'];
    if (pls is! List || pls.isEmpty || pls.first is! Map) return null;
    final eps = (pls.first as Map)['episodes'];
    return eps is List ? eps.length : null;
  }

  static bool _isExtraOrTrailer(String rawName) =>
      RegExp(r'预告|花絮|彩蛋|特辑|\bPV\b|\bSP\b', caseSensitive: true).hasMatch(rawName);

  /// 从剧集标题提取集数序号（预告/花絮/PV 返回 null，避免错配正片剧照）
  static int? extractEpisodeNumber(String rawName) {
    final clean = rawName.trim();
    if (clean.isEmpty || _isExtraOrTrailer(clean)) return null;
    final se = RegExp(r'S\d{1,2}E(\d{1,4})', caseSensitive: false).firstMatch(clean);
    if (se != null) return int.tryParse(se.group(1) ?? '');
    final cn = RegExp(r'第\s*0*(\d{1,4})\s*[话集期回]').firstMatch(clean);
    if (cn != null) return int.tryParse(cn.group(1) ?? '');
    final epPrefix = RegExp(r'(?:^|\s)E[Pp]?0*(\d{1,4})(?:\b|[^\d])').firstMatch(clean);
    if (epPrefix != null) return int.tryParse(epPrefix.group(1) ?? '');
    final leadNum = RegExp(r'^0*(\d{1,4})(?:[上中下]|\s|\(|（|\[|[-._]|$)').firstMatch(clean);
    if (leadNum != null) return int.tryParse(leadNum.group(1) ?? '');
    return null;
  }

  static List<Map<String, dynamic>> _mergeTmdbEpisodeStills(
    dynamic rawPlaylists,
    Map<int, Map<String, dynamic>> tmdbEpMap, {
    List<String> fallbackBackdrops = const [],
  }) {
    if (rawPlaylists is! List || (tmdbEpMap.isEmpty && fallbackBackdrops.isEmpty)) return const [];
    return [
      for (final pl in rawPlaylists.whereType<Map>())
        () {
          final map = Map<String, dynamic>.from(pl);
          final eps = map['episodes'];
          if (eps is List) {
            final epList = eps.whereType<Map>().toList();
            map['episodes'] = [
              for (var idx = 0; idx < epList.length; idx++)
                () {
                  final ep = Map<String, dynamic>.from(epList[idx]);
                  final epName = '${ep['name'] ?? ''}'.trim();
                  final epNum = _isExtraOrTrailer(epName) ? null : (extractEpisodeNumber(epName) ?? (idx + 1));
                  final tEp = epNum != null ? tmdbEpMap[epNum] : null;
                  final existingImg = '${ep['still'] ?? ep['thumb'] ?? ep['pic'] ?? ep['cover'] ?? ''}'.trim();
                  if (tEp != null) {
                    final tStill = '${tEp['still'] ?? ''}'.trim();
                    if (existingImg.isEmpty && tStill.isNotEmpty) {
                      ep['still'] = tStill;
                      ep['stillFromTmdb'] = true;
                    }
                    final tName = '${tEp['name'] ?? ''}'.trim();
                    if (tName.isNotEmpty && '${ep['tmdbName'] ?? ''}'.isEmpty) ep['tmdbName'] = tName;
                    final tOverview = '${tEp['overview'] ?? ''}'.trim();
                    if (tOverview.isNotEmpty && '${ep['subtitle'] ?? ep['overview'] ?? ''}'.trim().isEmpty) {
                      ep['overview'] = tOverview;
                      ep['subtitle'] = tOverview;
                    } else if (tName.isNotEmpty && '${ep['subtitle'] ?? ''}'.trim().isEmpty) {
                      ep['subtitle'] = tName;
                    }
                    final rt = tEp['runtime'];
                    if (rt is int && rt > 0 && '${ep['runtime'] ?? ''}'.trim().isEmpty) {
                      ep['runtime'] = '$rt 分钟';
                    }
                  }
                  if ('${ep['still'] ?? ep['thumb'] ?? ep['pic'] ?? ep['cover'] ?? ''}'.trim().isEmpty &&
                      fallbackBackdrops.isNotEmpty) {
                    ep['still'] = fallbackBackdrops[idx % fallbackBackdrops.length];
                    ep['stillFromTmdb'] = true;
                  }
                  return ep;
                }(),
            ];
          }
          return map;
        }(),
    ];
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

    final tmdbEpMap = <int, Map<String, dynamic>>{};
    if (tmdb['episodes'] is List) {
      for (final e in (tmdb['episodes'] as List).whereType<Map>()) {
        final numVal = e['episodeNumber'];
        if (numVal is int) tmdbEpMap[numVal] = Map<String, dynamic>.from(e);
      }
    }
    final backdrops = <String>[
      if (tmdb['backdrops'] is List)
        for (final b in (tmdb['backdrops'] as List))
          if ('$b'.trim().isNotEmpty) '$b'.trim(),
      if (tmdbBackdrop.isNotEmpty) tmdbBackdrop,
    ];
    final enrichedPls = _mergeTmdbEpisodeStills(base['playlists'], tmdbEpMap, fallbackBackdrops: backdrops);
    final enrichedRawPls = _mergeTmdbEpisodeStills(base['rawPlaylists'], tmdbEpMap, fallbackBackdrops: backdrops);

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
      if (tmdb['castList'] is List && (tmdb['castList'] as List).isNotEmpty) 'castList': tmdb['castList'],
      if (tmdb['reviews'] is List && (tmdb['reviews'] as List).isNotEmpty) 'reviews': tmdb['reviews'],
      if (tmdbDesc.isNotEmpty && (preferTmdbCover || existingDesc.length < 24)) 'description': tmdbDesc,
      if (enrichedPls.isNotEmpty) 'playlists': enrichedPls,
      if (enrichedRawPls.isNotEmpty) 'rawPlaylists': enrichedRawPls,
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
