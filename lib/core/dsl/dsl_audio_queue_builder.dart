import '../../domain/dsl/deep_page_models.dart';
import '../player/models/audio_metadata_cleaner.dart';
import '../player/models/music_track.dart';
import 'dsl_expression_and_extractors.dart';
import 'dsl_history_favorite_bridge.dart';

/// 将 DSL 列表（DataList / Grid / Rail / HeroBanner）整体构造成连续音频队列，支持切歌惰性解析直链
class DslAudioQueueBuilder {
  DslAudioQueueBuilder._();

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

    return AudioTrack(
      id: trackId,
      title: cleanTitle,
      artist: cleanArtist,
      url: trackUrl,
      coverUrl: itemCtx.coverUrl.isNotEmpty ? itemCtx.coverUrl : null,
      lyric: _str(row['lyric'] ?? row['lrc']).isNotEmpty ? _str(row['lyric'] ?? row['lrc']) : null,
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
  }) {
    final activeRow = scope['item'] is Map ? Map<String, dynamic>.from(scope['item'] as Map) : const <String, dynamic>{};
    final activeIdx = scope['index'] is int ? scope['index'] as int : 0;

    if (siblingItems == null || siblingItems.isEmpty) {
      final single = _buildTrack(
        pkg: pkg,
        rawAct: rawAct,
        evaluatedAct: evaluatedAct,
        baseScope: scope,
        row: activeRow,
        index: activeIdx,
        resolvedUrl: resolvedUrl,
      );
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
      final track = _buildTrack(
        pkg: pkg,
        rawAct: rawAct,
        evaluatedAct: evalAct,
        baseScope: scope,
        row: row,
        index: i,
        resolvedUrl: isActive ? resolvedUrl : null,
      );
      if (track.url.isEmpty) continue;
      if (isActive) current = track;
      playlist.add(track);
    }

    if (current == null) {
      current = _buildTrack(
        pkg: pkg,
        rawAct: rawAct,
        evaluatedAct: evaluatedAct,
        baseScope: scope,
        row: activeRow,
        index: activeIdx,
        resolvedUrl: resolvedUrl,
      );
      playlist.insert(0, current);
    }

    return (current: current, playlist: playlist);
  }
}
