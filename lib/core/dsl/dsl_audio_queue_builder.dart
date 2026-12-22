import 'dart:convert';
import '../../domain/dsl/deep_page_models.dart';
import '../player/models/audio_metadata_cleaner.dart';
import '../player/models/music_track.dart';
import '../router/hiker_action_parser.dart';
import 'dsl_expression_and_extractors.dart';
import 'dsl_history_favorite_bridge.dart';

/// 将 DSL 列表（DataList / Grid / Rail / HeroBanner）整体构造成连续音频队列，支持切歌惰性解析直链
class DslAudioQueueBuilder {
  DslAudioQueueBuilder._();

  static final RegExp _audioExtRe = RegExp(
    r'\.(?:mp3|m4a|m4b|flac|aac|wav|ogg|oga|opus|wma|ape|amr)(?:$|[?#&\s】\]\)])',
    caseSensitive: false,
  );

  static bool _isAudioUrlOrName(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return false;
    if (HikerActionParser.parseNavigation(s).kind == HikerNavKind.audio) return true;
    if (_audioExtRe.hasMatch(s)) return true;
    if (!s.contains('://') && s.length >= 24 && RegExp(r'^[A-Za-z0-9+/_-]+={0,2}$').hasMatch(s)) {
      try {
        final decoded = jsonDecode(utf8.decode(base64Decode(base64.normalize(s.replaceAll('-', '+').replaceAll('_', '/')))));
        if (decoded is Map) {
          final name = '${decoded['name'] ?? decoded['fileName'] ?? ''}'.trim();
          if (_audioExtRe.hasMatch(name)) return true;
          final play = decoded['playToken'] is String ? jsonDecode(decoded['playToken'] as String) : decoded['playToken'];
          if (play is Map && _audioExtRe.hasMatch('${play['fileName'] ?? play['name'] ?? ''}')) return true;
        }
      } catch (_) {}
    }
    return false;
  }

  static const Set<String> _audioMediaModes = {'audio', 'music', 'audiobook', 'pingshu', 'radio', 'podcast'};

  static int _clampInt(dynamic raw) {
    final n = raw is num ? raw.toInt() : int.tryParse('${raw ?? ''}'.trim()) ?? 0;
    return n.clamp(0, 600);
  }

  static bool _isTruthy(dynamic raw) => raw == true || raw == 1 || '${raw ?? ''}'.trim().toLowerCase() == 'true';

  /// 综合动作声明、媒体直链扩展名及网盘令牌内文件名判断是否为音频/音乐播放
  static bool isAudioPlayback({
    required Map<String, dynamic> act,
    required Map<String, dynamic> scope,
    required String streamUrl,
    dynamic candidateUrls,
  }) {
    final mediaType = _str(act['mediaType']).toLowerCase();
    if (_audioMediaModes.contains(mediaType)) return true;
    if (_isAudioUrlOrName(streamUrl)) return true;
    if (candidateUrls is Iterable) {
      for (final c in candidateUrls) {
        final raw = c is Map ? _str(c['url']) : _str(c);
        if (_isAudioUrlOrName(raw)) return true;
      }
    }
    final item = scope['item'] is Map ? scope['item'] as Map : const {};
    return _audioExtRe.hasMatch(_str(item['fileName'] ?? item['name'] ?? act['episodeTitle']));
  }

  static String _str(dynamic v) => v == null ? '' : v.toString().trim();

  static String _buildTrackId(DeepAppPackage pkg, int index, Map<String, dynamic> params, Map<String, dynamic> row, String title) {
    final key = _str(params['kwRid']).isNotEmpty
        ? _str(params['kwRid'])
        : (_str(params['id']).isNotEmpty ? _str(params['id']) : (_str(row['id']).isNotEmpty ? _str(row['id']) : title));
    return 'dsl_${pkg.id}_${index}_$key';
  }

  static AudioTrack _buildTrack({
    required DeepAppPackage pkg,
    required Map<String, dynamic> rawAct,
    required Map<String, dynamic> evaluatedAct,
    required Map<String, dynamic> baseScope,
    required Map<String, dynamic> row,
    required int index,
    required String? resolvedUrl,
  }) {
    final itemScope = {...baseScope, 'item': row, 'index': index};
    final itemCtx = DslHistoryFavoriteBridge.buildPlaybackContext(
      pkg: pkg,
      act: evaluatedAct,
      scope: itemScope,
    );
    final rawTitle = _str(evaluatedAct['title']).isNotEmpty ? _str(evaluatedAct['title']) : _str(row['title'] ?? row['name']);
    final rawArtist = _str(evaluatedAct['episodeTitle']).isNotEmpty
        ? _str(evaluatedAct['episodeTitle'])
        : _str(row['artist'] ?? row['subtitle']);
    final cleanTitle = AudioMetadataCleaner.cleanTitle(
      rawTitle.isNotEmpty ? rawTitle : pkg.name,
      fallbackTitle: rawArtist.isNotEmpty ? rawArtist : pkg.name,
    );
    final cleanArtist = AudioMetadataCleaner.cleanArtist(
      rawArtist,
      fallbackArtist: pkg.name,
    );
    final resolvePipe = _str(evaluatedAct['resolvePlayPipeline'] ?? rawAct['resolvePlayPipeline']);
    final itemParams = evaluatedAct['params'] is Map
        ? Map<String, dynamic>.from(evaluatedAct['params'] as Map)
        : const <String, dynamic>{};
    final directUrl = _str(evaluatedAct['url']).isNotEmpty ? _str(evaluatedAct['url']) : _str(row['url']);
    final trackId = _buildTrackId(pkg, index, itemParams, row, cleanTitle);

    final trackUrl = (resolvedUrl != null && resolvedUrl.trim().isNotEmpty)
        ? resolvedUrl.trim()
        : (resolvePipe.isNotEmpty
            ? 'dsl-resolve://${pkg.id}/$resolvePipe?idx=$index&id=${Uri.encodeComponent(trackId)}'
            : directUrl);

    final pageParams = <String, dynamic>{
      ...itemCtx.detailExtra,
      if (resolvePipe.isNotEmpty) '__dslResolvePlayPipeline': resolvePipe,
      if (itemParams.isNotEmpty) '__dslResolvePlayParams': itemParams,
      if (baseScope['state'] is Map) '__dslState': Map<String, dynamic>.from(baseScope['state'] as Map),
      '__dslTrackItem': Map<String, dynamic>.from(row),
    };

    final live = _isTruthy(evaluatedAct['isLive'] ?? row['isLive']);
    final audioMode = AudioMode.parse(
      _str(evaluatedAct['mediaType']).isNotEmpty ? _str(evaluatedAct['mediaType']) : _str(row['audioMode']),
      isAudiobook: _isTruthy(evaluatedAct['isAudiobook'] ?? row['isAudiobook']),
      isLive: live,
    );
    final rawBookId = _str(evaluatedAct['bookId'] ?? row['bookId']);
    final effectiveBookId = rawBookId.isNotEmpty
        ? rawBookId
        : (audioMode.isSpokenContent ? (itemCtx.detailUri.isNotEmpty ? itemCtx.detailUri : pkg.id) : null);
    final chIdx = (evaluatedAct['chapterIndex'] is num)
        ? (evaluatedAct['chapterIndex'] as num).toInt()
        : (int.tryParse(_str(evaluatedAct['chapterIndex'])) ?? index);
    final albumName = _str(evaluatedAct['album']).isNotEmpty ? _str(evaluatedAct['album']) : _str(evaluatedAct['title']);

    return AudioTrack(
      id: trackId,
      title: cleanTitle,
      artist: cleanArtist,
      album: albumName.isNotEmpty ? albumName : null,
      url: trackUrl,
      coverUrl: itemCtx.coverUrl.isNotEmpty ? itemCtx.coverUrl : null,
      lyric: _str(row['lyric'] ?? row['lrc']).isNotEmpty ? _str(row['lyric'] ?? row['lrc']) : null,
      isAudiobook: audioMode.isSpokenContent,
      audioMode: audioMode,
      isLive: live || audioMode.isLiveRadio,
      skipIntroSec: _clampInt(evaluatedAct['skipIntroSec'] ?? row['skipIntroSec']),
      skipOutroSec: _clampInt(evaluatedAct['skipOutroSec'] ?? row['skipOutroSec']),
      textPipeline: _str(evaluatedAct['textPipeline']).isNotEmpty ? _str(evaluatedAct['textPipeline']) : null,
      epgPipeline: _str(evaluatedAct['epgPipeline']).isNotEmpty ? _str(evaluatedAct['epgPipeline']) : null,
      extractAudioOnly: _isTruthy(evaluatedAct['extractAudioOnly'] ?? row['extractAudioOnly']),
      bookId: effectiveBookId,
      chapterIndex: chIdx,
      ruleTitle: pkg.name,
      detailUrl: itemCtx.detailUri.isNotEmpty ? itemCtx.detailUri : null,
      sourceUrl: itemCtx.sourceRef,
      pageParams: pageParams,
    );
  }

  static ({AudioTrack current, List<AudioTrack> playlist}) buildQueue({
    required DeepAppPackage pkg,
    required Map<String, dynamic> rawAct,
    required Map<String, dynamic> evaluatedAct,
    required Map<String, dynamic> scope,
    required String resolvedUrl,
    List<Map<String, dynamic>>? siblingItems,
    String sourceSummary = '',
  }) {
    final activeRow = scope['item'] is Map ? Map<String, dynamic>.from(scope['item'] as Map) : const <String, dynamic>{};
    final activeIdx = scope['index'] is int ? scope['index'] as int : 0;

    final trackSummary = sourceSummary.trim();
    AudioTrack withSummary(AudioTrack t) => trackSummary.isEmpty
        ? t
        : t.copyWith(pageParams: {...?t.pageParams, 'sourceSummary': trackSummary});

    if (siblingItems == null || siblingItems.isEmpty) {
      final single = withSummary(_buildTrack(
        pkg: pkg,
        rawAct: rawAct,
        evaluatedAct: evaluatedAct,
        baseScope: scope,
        row: activeRow,
        index: activeIdx,
        resolvedUrl: resolvedUrl,
      ));
      return (current: single, playlist: [single]);
    }

    final playlist = <AudioTrack>[];
    AudioTrack? current;
    final clampedActiveIdx = activeIdx.clamp(0, siblingItems.length - 1);

    for (var i = 0; i < siblingItems.length; i++) {
      final row = siblingItems[i];
      final evalObj = DslExpressionAndExtractors.evaluate(rawAct, {...scope, 'item': row, 'index': i});
      final evalAct = evalObj is Map ? Map<String, dynamic>.from(evalObj) : evaluatedAct;
      final isActive = i == clampedActiveIdx;
      final rawTrack = _buildTrack(
        pkg: pkg,
        rawAct: rawAct,
        evaluatedAct: evalAct,
        baseScope: scope,
        row: row,
        index: i,
        resolvedUrl: isActive ? resolvedUrl : null,
      );
      if (rawTrack.url.isEmpty) continue;
      final track = isActive ? withSummary(rawTrack) : rawTrack;
      if (isActive) current = track;
      playlist.add(track);
    }

    if (current == null) {
      current = withSummary(_buildTrack(
        pkg: pkg,
        rawAct: rawAct,
        evaluatedAct: evaluatedAct,
        baseScope: scope,
        row: activeRow,
        index: activeIdx,
        resolvedUrl: resolvedUrl,
      ));
      playlist.insert(0, current);
    }

    return (current: current, playlist: playlist);
  }
}
