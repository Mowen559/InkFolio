import 'dart:convert';
import 'package:flutter/material.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../../presentation/dsl/deep_app_host_page.dart';
import '../database/app_database.dart';
import '../history/history_replay_service.dart';
import '../player/models/audio_metadata_cleaner.dart';
import '../player/models/music_track.dart';
import '../router/hiker_media_router.dart';
import 'dsl_detail_uri_codec.dart';
import 'dsl_isolate_executor.dart';

/// 墨海「我的收藏」跨规则与音视频回溯协调器（兼容 DeepApp 歌单/单曲、音频舞台与海阔规则详情页）
class DslFavoriteReplayHelper {
  DslFavoriteReplayHelper._();

  @visibleForTesting
  static Future<void> Function(NavigatorState navigator, AudioTrack track)? debugAudioTrackLauncher;

  static String _str(dynamic value) => DslDetailUriCodec.str(value);

  static bool isAudioFavoriteEntry({
    required String detailUrl,
    String? title,
    HikerRule? matchedRule,
  }) {
    final trimmed = detailUrl.trim();
    if (trimmed.startsWith('audio_fav_')) return true;
    final ref = DslDetailUriCodec.parseDetailUri(trimmed);
    final mediaType = _str(ref?.routeParams['mediaType']).toLowerCase();
    if (mediaType == 'audio' || mediaType == 'music' || mediaType == 'audiobook') return true;
    if (_str(ref?.routeParams['kwRid']).isNotEmpty || _str(ref?.routeParams['wyId']).isNotEmpty) {
      return true;
    }
    return false;
  }

  static Future<HikerRule?> resolveFullRule(HikerRule? matchedRule, String ruleTitle) async {
    try {
      HikerRule? candidate = matchedRule;
      if (candidate == null && ruleTitle.trim().isNotEmpty && ruleTitle != '默认') {
        candidate = await AppDatabase.instance.getRuleByTitle(ruleTitle.trim());
      }
      if (candidate != null && !candidate.isDeepApp && candidate.findRule == null && candidate.sourceJson == null) {
        final full = await AppDatabase.instance.getRuleById(candidate.id);
        if (full != null) return full;
      }
      return candidate;
    } catch (_) {
      return matchedRule;
    }
  }

  static Future<DeepAppPackage?> _resolvePackage(DslDetailRef ref, HikerRule? matchedRule) async {
    try {
      final pkg = await DslAppRepository.resolveAppById(ref.appId);
      if (pkg != null) return pkg;
    } catch (_) {}
    if (matchedRule != null && matchedRule.isDeepApp) {
      var sourceJson = matchedRule.sourceJson;
      if (sourceJson == null || sourceJson.trim().isEmpty) {
        try {
          sourceJson = (await AppDatabase.instance.getRuleById(matchedRule.id))?.sourceJson;
        } catch (_) {}
      }
      if (sourceJson != null && sourceJson.trim().isNotEmpty) {
        try {
          return DeepAppPackage.fromJson(jsonDecode(sourceJson) as Map<String, dynamic>);
        } catch (_) {}
      }
    }
    return null;
  }

  static String? _inferAudioResolvePipeline(DeepAppPackage pkg) {
    String? scanNode(DeepNodeDefinition node) {
      for (final act in node.onClick) {
        if (_str(act['type']) == 'playMedia' && _str(act['resolvePlayPipeline']).isNotEmpty) {
          return _str(act['resolvePlayPipeline']);
        }
      }
      for (final list in node.events.values) {
        for (final act in list) {
          if (_str(act['type']) == 'playMedia' && _str(act['resolvePlayPipeline']).isNotEmpty) {
            return _str(act['resolvePlayPipeline']);
          }
        }
      }
      if (node.itemTemplate != null) {
        final found = scanNode(node.itemTemplate!);
        if (found != null) return found;
      }
      for (final c in node.children) {
        final found = scanNode(c);
        if (found != null) return found;
      }
      return null;
    }

    for (final page in pkg.pages.values) {
      final found = scanNode(page.root);
      if (found != null) return found;
    }
    return pkg.pipelines.containsKey('resolveSongUrl') ? 'resolveSongUrl' : null;
  }

  static ({String trackTitle, String trackArtist}) _splitTitleAndArtist(
    String rawTitle,
    String explicitArtist,
    String ruleTitle,
  ) {
    var cleanT = rawTitle.trim();
    var cleanA = explicitArtist.trim();
    if (cleanA.isEmpty && cleanT.contains(' - ')) {
      final parts = cleanT.split(' - ');
      if (parts.length >= 2) {
        cleanT = parts.first.trim();
        cleanA = parts.sublist(1).join(' - ').trim();
      }
    }
    return (
      trackTitle: AudioMetadataCleaner.cleanTitle(cleanT, fallbackTitle: ruleTitle.isNotEmpty ? ruleTitle : '音频'),
      trackArtist: AudioMetadataCleaner.cleanArtist(cleanA, fallbackArtist: ruleTitle.isNotEmpty ? ruleTitle : '未知歌手'),
    );
  }

  static Future<bool> _tryReplayAudioFavorite(
    NavigatorState navigator, {
    required String detailUrl,
    required String title,
    required String ruleTitle,
    String? picUrl,
    HikerRule? matchedRule,
  }) async {
    try {
      final histRows = await AppDatabase.instance.getHistoryList(limit: 200);
      final targetMeta = _splitTitleAndArtist(title, '', ruleTitle);
      for (final row in histRows) {
        final rowDetail = _str(row['detail_url']);
        final rowRule = _str(row['rule_title']);
        final rowSeries = _str(row['series_title']);
        final matchedExact = rowDetail.isNotEmpty && rowDetail == detailUrl;
        final matchedTitle = rowRule == ruleTitle &&
            (rowSeries == targetMeta.trackTitle || rowSeries == title.trim());
        if (matchedExact || matchedTitle) {
          final ok = await HistoryReplayService.replayWithNavigator(
            navigator,
            row,
            matchedRule: matchedRule,
          );
          if (ok) return true;
        }
      }
    } catch (_) {}

    final ref = DslDetailUriCodec.parseDetailUri(detailUrl);
    if (ref == null) return false;
    final pkg = await _resolvePackage(ref, matchedRule);
    if (pkg == null) return false;

    final resolvePipe = _inferAudioResolvePipeline(pkg);
    if (resolvePipe == null || resolvePipe.isEmpty) return false;

    final rp = ref.routeParams;
    final split = _splitTitleAndArtist(title, _str(rp['artist']), pkg.name);
    final resolveParams = <String, dynamic>{
      ...rp,
      if (_str(rp['title']).isEmpty) 'title': split.trackTitle,
      if (_str(rp['artist']).isEmpty && split.trackArtist != '未知歌手' && split.trackArtist != pkg.name)
        'artist': split.trackArtist,
      if (_str(rp['quality']).isEmpty) 'quality': '320kmp3',
    };
    final trackId = _str(rp['kwRid']).isNotEmpty
        ? _str(rp['kwRid'])
        : (_str(rp['id']).isNotEmpty ? _str(rp['id']) : detailUrl);

    final track = AudioTrack(
      id: 'dsl_fav_${pkg.id}_$trackId',
      title: split.trackTitle,
      artist: split.trackArtist,
      url: 'dsl-resolve://${pkg.id}/$resolvePipe?id=${Uri.encodeComponent(trackId)}',
      coverUrl: (picUrl ?? '').trim().isNotEmpty ? picUrl!.trim() : null,
      isAudiobook: _str(rp['mediaType']).toLowerCase() == 'audiobook',
      ruleTitle: pkg.name,
      detailUrl: detailUrl,
      rule: matchedRule,
      pageParams: {
        '__dslAppId': pkg.id,
        '__dslResolvePlayPipeline': resolvePipe,
        '__dslResolvePlayParams': resolveParams,
        '__dslTrackItem': resolveParams,
      },
    );
    final launcher = debugAudioTrackLauncher ??
        (nav, t) => HikerMediaRouter.openAudioWithNavigator(nav, t);
    await launcher(navigator, track);
    return true;
  }

  /// 从墨海「收藏与足迹」或历史回溯打开 DeepApp 详情页 / 歌单页
  static Future<bool> tryOpenDslDetail(
    NavigatorState navigator, {
    required String detailUrl,
    String? sourceUrl,
    Map<String, dynamic>? extra,
    HikerRule? matchedRule,
    String? title,
    String? cover,
    String? autoPlayEpisodeTitle,
    int? progressSec,
  }) async {
    final ref = DslDetailUriCodec.resolveDetailRef(
      detailUrl: detailUrl,
      sourceUrl: sourceUrl,
      extra: extra,
      matchedRule: matchedRule,
      title: title,
      cover: cover,
    );
    if (ref == null) return false;

    final pkg = await _resolvePackage(ref, matchedRule);
    if (pkg == null) return false;

    String? targetPage;
    if (pkg.mobilePages.containsKey(ref.page)) {
      targetPage = ref.page;
    } else if (_str(ref.routeParams['mediaType']).toLowerCase() != 'audio') {
      if (pkg.mobilePages.containsKey('playlist') && _str(ref.routeParams['id']).isNotEmpty) {
        targetPage = 'playlist';
      } else if (pkg.mobilePages.containsKey(pkg.entryPage)) {
        targetPage = pkg.entryPage;
      }
    }
    if (targetPage == null) return false;

    final routeParams = <String, dynamic>{
      ...ref.routeParams,
      if ((autoPlayEpisodeTitle ?? '').trim().isNotEmpty) 'autoPlayEpisodeTitle': autoPlayEpisodeTitle!.trim(),
      if ((progressSec ?? 0) > 3) 'initialProgress': progressSec,
    };
    await navigator.push(
      MaterialPageRoute(
        builder: (_) => DeepAppHostPage(pkg: pkg, initialPage: targetPage!, routeParams: routeParams),
      ),
    );
    return true;
  }

  /// 墨海「我的收藏」统一点击回溯入口：支持音频舞台续播、DeepApp 详情/歌单跳转与海阔规则完整重入
  static Future<void> openFavoriteEntry(
    BuildContext context,
    Map<String, dynamic> item, {
    required String title,
    required String ruleTitle,
    required String detailUrl,
    String? picUrl,
    HikerRule? matchedRule,
    int fallbackIndex = 0,
  }) async {
    final nav = Navigator.of(context);
    final fullRule = await resolveFullRule(matchedRule, ruleTitle);

    if (isAudioFavoriteEntry(detailUrl: detailUrl, title: title, matchedRule: fullRule)) {
      final playedAudio = await _tryReplayAudioFavorite(
        nav,
        detailUrl: detailUrl,
        title: title,
        ruleTitle: ruleTitle,
        picUrl: picUrl,
        matchedRule: fullRule,
      );
      if (playedAudio || !context.mounted) return;
    }

    final openedDsl = await tryOpenDslDetail(
      nav,
      detailUrl: detailUrl,
      matchedRule: fullRule,
      title: title,
      cover: picUrl,
    );
    if (openedDsl || !context.mounted) return;

    if (detailUrl.trim().startsWith('${DslDetailUriCodec.scheme}://')) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('该收藏所属小程序尚未安装或无可回溯页面')),
      );
      return;
    }

    final effectiveRule = fullRule ??
        HikerRule(id: 'fav_$fallbackIndex', title: ruleTitle, author: '', version: '1.0', url: detailUrl);
    await nav.pushNamed('/detail', arguments: {
      'rule': effectiveRule,
      'item': RuleItem(title: title, img: picUrl, url: detailUrl),
      'targetUrl': detailUrl,
    });
  }
}
