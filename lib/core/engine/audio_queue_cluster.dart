import '../../domain/models/col_type.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../../presentation/components/hiker_rich_text.dart';
import '../player/models/audio_metadata_cleaner.dart';
import '../player/models/music_track.dart';
import '../router/hiker_action_parser.dart';
import '../router/hiker_media_router.dart';

/// 从海阔首页/二级列表同页兄弟条目提取连续音乐播放队列的聚类器
class AudioQueueCluster {
  AudioQueueCluster._();

  static final RegExp _audioExtRe = RegExp(
    r'\.(?:mp3|flac|aac|wav|ogg|oga|opus|m4a|wma|ape|m4b|aa|aax)(?:$|[?#;@])',
    caseSensitive: false,
  );
  static final RegExp _audioRestPathRe = RegExp(
    r'/(?:mp3|m4a|flac|aac|ogg|wav|opus)(?:/|\d|[?#;@]|$)',
    caseSensitive: false,
  );
  static final RegExp _musicTagRe = RegExp(
    r'#isMusic=true#|#isAudio=true#|#isVideo=false#',
    caseSensitive: false,
  );
  static final RegExp _nonMediaSchemeRe = RegExp(
    r'^(?:hiker://|toast://|copy://|share://|input://|select://|confirm://|refresh://|back://|about:|javascript:|rule://|pics://|read://)',
    caseSensitive: false,
  );
  static final RegExp _nonArtistSuffixRe = RegExp(
    r'^(?:\d+|第?\d+[集话期章回]|mp3|flac|m4a|aac|wav|hq|sq|hd|无损|高品质|试听)$',
    caseSensitive: false,
  );
  static final RegExp _durationLikeRe = RegExp(r'^\d{1,2}:\d{2}(?::\d{2})?$');

  /// 判断原始 URL 是否指向可播放音频（兼容 `#isMusic=true#` 与 REST 无后缀路径如 `/mp3/1`）
  static bool isAudioUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return false;
    if (_musicTagRe.hasMatch(trimmed)) return true;
    final clean = HikerActionParser.extractUrlAndHeaders(trimmed).url.trim();
    return _audioExtRe.hasMatch(clean) || _audioRestPathRe.hasMatch(clean);
  }

  /// 拆分 `"歌名 - 歌手"` 格式标题并清洗富文本标记
  static ({String title, String artist}) splitTitleAndArtist(
    String rawTitle, {
    String? desc,
    String? fallbackRuleTitle,
    String defaultArtist = '音频',
  }) {
    final plain = HikerRichText.getPlainText(rawTitle).trim();
    for (final sep in const [' - ', ' — ', ' – ']) {
      final idx = plain.lastIndexOf(sep);
      if (idx > 0 && idx + sep.length < plain.length) {
        final left = plain.substring(0, idx).trim();
        final right = plain.substring(idx + sep.length).trim();
        if (left.isNotEmpty &&
            right.isNotEmpty &&
            right.length <= 40 &&
            !_nonArtistSuffixRe.hasMatch(right)) {
          return (
            title: AudioMetadataCleaner.cleanTitle(left, fallbackTitle: fallbackRuleTitle),
            artist: AudioMetadataCleaner.cleanArtist(right, fallbackArtist: defaultArtist),
          );
        }
      }
    }

    final cleanTitle = AudioMetadataCleaner.cleanTitle(
      plain.isNotEmpty ? plain : rawTitle,
      fallbackTitle: fallbackRuleTitle,
    );
    final plainDesc = desc != null ? HikerRichText.getPlainText(desc).trim() : '';
    final candidateArtist = (plainDesc.isNotEmpty &&
            plainDesc.length <= 28 &&
            !plainDesc.contains('\n') &&
            !_durationLikeRe.hasMatch(plainDesc) &&
            !plainDesc.startsWith('http'))
        ? plainDesc
        : (fallbackRuleTitle ?? '');
    return (
      title: cleanTitle,
      artist: AudioMetadataCleaner.cleanArtist(candidateArtist, fallbackArtist: defaultArtist),
    );
  }

  /// 判断列表条目是否可作为同页音频队列成员
  static bool isPlayableAudioItem(
    RuleItem item, {
    HikerRule? rule,
    ArticleColType? anchorColType,
  }) {
    final rawUrl = (item.url ?? '').trim();
    if (rawUrl.isEmpty || rawUrl == 'hiker://empty') return false;
    if (_nonMediaSchemeRe.hasMatch(rawUrl)) return false;
    if (rawUrl.contains('@rule=')) return false;
    if (item.colType == ArticleColType.blankBlock ||
        item.colType == ArticleColType.bigBlankBlock ||
        item.colType == ArticleColType.line ||
        item.colType == ArticleColType.lineBlank ||
        item.colType == ArticleColType.scrollButton) {
      return false;
    }

    if (item.extra['isMusic'] == true || isAudioUrl(rawUrl)) return true;

    final hasLazyRule = rawUrl.contains('@lazyRule=') || rawUrl.contains('@lazy=');
    final prefersAudio = HikerMediaRouter.prefersAudio(rule);
    if (hasLazyRule && (prefersAudio || anchorColType == null || item.colType == anchorColType)) {
      return true;
    }

    if (prefersAudio &&
        anchorColType != null &&
        item.colType == anchorColType &&
        (rawUrl.startsWith('http://') || rawUrl.startsWith('https://')) &&
        !rawUrl.contains('#noHistory#')) {
      return true;
    }
    return false;
  }

  static final RegExp _audiobookContextRe = RegExp(
    r'audiobook|听书|有声|评书|广播剧|相声|fm|电台|播客',
    caseSensitive: false,
  );

  /// 判断当前音频上下文是否属于有声听书/播客（需启用全队列断点与正倒序抽屉）
  static bool isAudiobookContext({
    HikerRule? rule,
    String? albumTitle,
    String? detailUrl,
  }) {
    final hint = '${rule?.group ?? ''} ${rule?.title ?? ''} ${rule?.type ?? ''} ${albumTitle ?? ''}';
    if (!_audiobookContextRe.hasMatch(hint)) return false;
    final cleanDetail = (detailUrl ?? '').trim();
    return cleanDetail.isNotEmpty && cleanDetail != 'hiker://empty';
  }

  static AudioMode inferAudioMode({HikerRule? rule, String? albumTitle, bool isLive = false, String? explicitMode}) {
    final hint = '${rule?.group ?? ''} ${rule?.title ?? ''} ${rule?.type ?? ''} ${albumTitle ?? ''}';
    if (isLive || RegExp(r'fm|电台|广播', caseSensitive: false).hasMatch(hint)) {
      if (explicitMode == null && RegExp(r'fm|电台|广播', caseSensitive: false).hasMatch(hint)) return AudioMode.radio;
    }
    final parsed = AudioMode.parse(explicitMode, isLive: isLive);
    if (parsed != AudioMode.music) return parsed;
    if (RegExp(r'评书|相声', caseSensitive: false).hasMatch(hint)) return AudioMode.pingshu;
    if (RegExp(r'播客|podcast', caseSensitive: false).hasMatch(hint)) return AudioMode.podcast;
    if (_audiobookContextRe.hasMatch(hint)) return AudioMode.audiobook;
    return AudioMode.music;
  }

  /// 从同页列表项聚类生成有序音频播放列表，并返回对齐到当前点击曲目的队列结果
  static ({AudioTrack current, List<AudioTrack> playlist}) buildPlaylist({
    required List<RuleItem>? frameItems,
    required RuleItem? anchorItem,
    required AudioTrack activeTrack,
    HikerRule? rule,
    String? detailUrl,
    Map<String, dynamic>? pageParams,
  }) {
    final effectiveDetailUrl = (detailUrl ?? activeTrack.detailUrl ?? '').trim();
    final inferredMode = inferAudioMode(
      rule: rule,
      albumTitle: activeTrack.album,
      isLive: activeTrack.isLive || anchorItem?.extra['isLive'] == true,
      explicitMode: anchorItem?.extra['audioMode']?.toString() ?? (activeTrack.audioMode != AudioMode.music ? activeTrack.audioMode.name : null),
    );
    final isAudiobook = activeTrack.effectiveIsAudiobook ||
        inferredMode.isSpokenContent ||
        isAudiobookContext(
          rule: rule,
          albumTitle: activeTrack.album,
          detailUrl: effectiveDetailUrl,
        );
    final effectiveBookId = (activeTrack.bookId ?? '').trim().isNotEmpty
        ? activeTrack.bookId
        : (isAudiobook && effectiveDetailUrl.isNotEmpty ? effectiveDetailUrl : null);
    final seriesName = (activeTrack.album ?? anchorItem?.extra['__seriesTitle']?.toString() ?? '').trim();
    final effectiveAlbum = seriesName.isNotEmpty ? seriesName : null;
    final cleanedAnchor = _enrichTrack(
      activeTrack,
      rawTitle: anchorItem?.title ?? activeTrack.title,
      desc: anchorItem?.desc,
      ruleTitle: activeTrack.ruleTitle ?? rule?.title,
      album: effectiveAlbum,
      isAudiobook: isAudiobook,
      bookId: effectiveBookId,
      chapterIndex: activeTrack.chapterIndex ?? 0,
    );
    if (frameItems == null || frameItems.isEmpty) {
      return (current: cleanedAnchor, playlist: [cleanedAnchor]);
    }

    final anchorUrlKey = _normalizeKey(activeTrack.sourceUrl ?? anchorItem?.url ?? activeTrack.url);
    final anchorColType = anchorItem?.colType;
    final List<AudioTrack> playlist = [];
    final Set<String> seenKeys = <String>{};
    AudioTrack? matchedCurrent;

    for (final candidate in frameItems) {
      final rawUrl = (candidate.url ?? '').trim();
      final isAnchor = anchorItem != null &&
          (identical(candidate, anchorItem) ||
              (_normalizeKey(rawUrl).isNotEmpty &&
                  _normalizeKey(rawUrl) == anchorUrlKey &&
                  candidate.title == anchorItem.title));

      if (!isAnchor && !isPlayableAudioItem(candidate, rule: rule, anchorColType: anchorColType)) {
        continue;
      }

      if (isAnchor) {
        final key = '${_normalizeKey(cleanedAnchor.id)}|${cleanedAnchor.title}';
        if (seenKeys.add(key)) {
          final anchored = cleanedAnchor.copyWith(chapterIndex: playlist.length);
          playlist.add(anchored);
          matchedCurrent ??= anchored;
        }
        continue;
      }

      final meta = splitTitleAndArtist(
        candidate.title,
        desc: candidate.desc,
        fallbackRuleTitle: rule?.title ?? activeTrack.ruleTitle,
      );
      final trackId = rawUrl;
      final dedupeKey = '${_normalizeKey(trackId)}|${meta.title}';
      if (!seenKeys.add(dedupeKey)) continue;

      playlist.add(AudioTrack(
        id: trackId,
        title: meta.title,
        artist: meta.artist,
        album: cleanedAnchor.album,
        url: rawUrl,
        coverUrl: (candidate.img != null && candidate.img!.trim().isNotEmpty)
            ? candidate.img
            : activeTrack.coverUrl,
        lyric: candidate.extra['lyric']?.toString() ?? candidate.extra['lrc']?.toString(),
        isAudiobook: isAudiobook,
        audioMode: inferredMode != AudioMode.music ? inferredMode : (isAudiobook ? AudioMode.audiobook : AudioMode.music),
        isLive: inferredMode.isLiveRadio || candidate.extra['isLive'] == true,
        bookId: effectiveBookId,
        chapterIndex: playlist.length,
        ruleTitle: rule?.title ?? activeTrack.ruleTitle,
        detailUrl: detailUrl ?? activeTrack.detailUrl,
        sourceUrl: rawUrl,
        rule: rule ?? activeTrack.rule,
        pageParams: pageParams ?? candidate.extra['pageParams'] as Map<String, dynamic>? ?? activeTrack.pageParams,
      ));
    }

    if (matchedCurrent == null) {
      final inserted = cleanedAnchor.copyWith(chapterIndex: 0);
      playlist.insert(0, inserted);
      matchedCurrent = inserted;
    }
    return (current: matchedCurrent, playlist: playlist);
  }

  static AudioTrack _enrichTrack(
    AudioTrack base, {
    required String rawTitle,
    String? desc,
    String? ruleTitle,
    String? album,
    bool isAudiobook = false,
    String? bookId,
    int? chapterIndex,
  }) {
    final meta = splitTitleAndArtist(
      rawTitle,
      desc: desc,
      fallbackRuleTitle: ruleTitle,
    );
    return AudioTrack(
      id: base.id,
      title: meta.title,
      artist: meta.artist,
      album: album ?? base.album,
      url: base.url,
      coverUrl: base.coverUrl,
      duration: base.duration,
      lyric: base.lyric,
      lyricSource: base.lyricSource,
      isAudiobook: base.isAudiobook || isAudiobook,
      audioMode: base.audioMode != AudioMode.music ? base.audioMode : (isAudiobook ? AudioMode.audiobook : AudioMode.music),
      isLive: base.isLive,
      bookId: base.bookId ?? bookId,
      chapterIndex: base.chapterIndex ?? chapterIndex,
      ruleTitle: ruleTitle ?? base.ruleTitle,
      detailUrl: base.detailUrl,
      sourceUrl: base.sourceUrl,
      rule: base.rule,
      pageParams: base.pageParams,
    );
  }

  static String _normalizeKey(String? raw) {
    final trimmed = (raw ?? '').trim();
    if (trimmed.isEmpty) return '';
    return HikerActionParser.extractUrlAndHeaders(trimmed).url.trim();
  }
}
