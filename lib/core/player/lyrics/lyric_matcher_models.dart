/// 歌词元数据清洗结果
class CleanedTrackMeta {
  final String cleanTitle;
  final String cleanArtist;
  final List<String> versionTags;
  final bool isInstrumental;
  final bool isLive;

  const CleanedTrackMeta({
    required this.cleanTitle,
    required this.cleanArtist,
    this.versionTags = const [],
    this.isInstrumental = false,
    this.isLive = false,
  });
}

/// 在线/本地歌词候选条目
class LyricCandidate {
  final String id;
  final String title;
  final String artist;
  final String? album;
  final int? durationSec;
  final String source; // 'local_file' | 'plugin' | 'lrclib' | 'kuwo' | 'kugou' | 'netease' | 'qq'
  final String sourceLabel;
  final String lyric;
  final bool isSynced;
  final int score;

  const LyricCandidate({
    required this.id,
    required this.title,
    required this.artist,
    this.album,
    this.durationSec,
    required this.source,
    required this.sourceLabel,
    required this.lyric,
    required this.isSynced,
    this.score = 0,
  });

  LyricCandidate copyWith({int? score, String? lyric}) {
    return LyricCandidate(
      id: id,
      title: title,
      artist: artist,
      album: album,
      durationSec: durationSec,
      source: source,
      sourceLabel: sourceLabel,
      lyric: lyric ?? this.lyric,
      isSynced: isSynced,
      score: score ?? this.score,
    );
  }
}

/// 歌词自动匹配结果
class LyricMatchOutcome {
  final bool matched;
  final String lyric;
  final String source;
  final String sourceLabel;
  final int score;
  final List<LyricCandidate> candidates;

  const LyricMatchOutcome({
    required this.matched,
    required this.lyric,
    required this.source,
    required this.sourceLabel,
    required this.score,
    this.candidates = const [],
  });
}

/// 歌词过滤与有声书判别辅助函数
class LyricTextSanitizer {
  LyricTextSanitizer._();

  static final RegExp _chapterRegex = RegExp(r'第\s*[0-9一二三四五六七八九十百千]+\s*[章节回集期话讲部]');
  static final RegExp _audiobookKeywords = RegExp(
    r'(有声书|有声小说|听书|评书|相声|广播剧|播客|网文朗读|演播|单田芳|刘兰芳|田连元|郭德纲|袁阔成)',
  );
  static final RegExp _adRegex = RegExp(
    r'(微信|公众号|关注|微博|抖音|提供|未经许可|商用|侵权必究|制作：|QQ群|网易云音乐|酷狗音乐|QQ音乐)',
    caseSensitive: false,
  );

  /// 判别当前曲目是否为听书 / 有声小说 / 播客长音频（防止乱匹配流行歌曲歌词）
  static bool isAudiobookTrack({
    required String title,
    String artist = '',
    int? durationSec,
    bool explicitAudiobook = false,
  }) {
    if (explicitAudiobook) return true;
    final t = title.toLowerCase();
    final a = artist.toLowerCase();
    if (_chapterRegex.hasMatch(t) || _chapterRegex.hasMatch(a)) return true;
    if (_audiobookKeywords.hasMatch(t) || _audiobookKeywords.hasMatch(a)) return true;
    if (durationSec != null && durationSec > 1080) return true;
    return false;
  }

  /// 清洗 LRC 中的广告/垃圾行，保留标准元数据与时间轴唱词
  static String sanitizeLrcText(String lrc) {
    if (lrc.trim().isEmpty) return '';
    final lines = lrc.split(RegExp(r'\r?\n'));
    final result = <String>[];
    for (final raw in lines) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;
      if (trimmed.startsWith('[ti:') ||
          trimmed.startsWith('[ar:') ||
          trimmed.startsWith('[al:') ||
          trimmed.startsWith('[offset:')) {
        result.add(trimmed);
        continue;
      }
      final pureText = trimmed.replaceAll(RegExp(r'\[\d{1,}:\d{2}(?:[.:]\d{1,4})?\]'), '').trim();
      if (pureText.isNotEmpty && _adRegex.hasMatch(pureText) && pureText.length < 30) {
        continue;
      }
      result.add(trimmed);
    }
    return result.join('\n');
  }
}
