import 'dart:math';
import 'lyric_matcher_models.dart';

/// 音频元数据清洗、真实唱词校验与时长门控加权评分器 (100% 对齐桌面端 LyricMatchEngine)
class LyricMatcherScorer {
  LyricMatcherScorer._();

  static final RegExp _creditMetaRegex = RegExp(
    r'(作词|作曲|编曲|制作|监制|混音|录音|母带|吉他|贝斯|鼓|键盘|弦乐|合声|企划|统筹|封面|发行|出品|OP|SP|词：|曲：|编：|Arranger|Producer|Composer|Lyricist|Publisher)',
    caseSensitive: false,
  );
  static final RegExp _noiseTagRegex = RegExp(
    r'\[(320k|128k|192k|flac|wav|hi-?res|无损|sq|hq|mp3|mv|官方|首发|超清|标清|hd|fhd).*?\]|【(320k|128k|192k|flac|wav|hi-?res|无损|sq|hq|mp3|mv|官方|首发|超清|标清|hd|fhd).*?】',
    caseSensitive: false,
  );

  /// 严格校验是否包含至少 3 行真实演唱唱词（过滤纯人员名单/空壳）
  static bool hasActualLyricContent(String? lrcText) {
    if (lrcText == null || lrcText.trim().isEmpty) return false;
    var validCount = 0;
    for (final raw in lrcText.split(RegExp(r'\r?\n'))) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;
      final text = trimmed
          .replaceAll(RegExp(r'\[\d{1,}:[0-9:.\-]+\]'), '')
          .replaceAll(RegExp(r'\[[a-zA-Z]+:[^\]]*\]'), '')
          .trim();
      if (text.length >= 2 && !_creditMetaRegex.hasMatch(text)) {
        validCount++;
        if (validCount >= 3) return true;
      }
    }
    return false;
  }

  /// 清洗歌曲标题与歌手，自动从 "歌手 - 歌名" 分离并提取版本标签
  static CleanedTrackMeta cleanTrackMetadata(String rawTitle, [String rawArtist = '']) {
    var title = rawTitle.trim();
    var artist = rawArtist.trim();

    title = title.replaceAll(RegExp(r'\.(mp3|flac|wav|m4a|ogg|aac|webm|ape|wma|opus)$', caseSensitive: false), '').trim();
    title = title.replaceFirst(RegExp(r'^(\d{1,3})[\s\.\-_]+'), '').trim();
    title = title.replaceAll(_noiseTagRegex, ' ').trim();

    final versionTags = <String>[];
    void recordTag(String kw, String tag) {
      final reg = RegExp('[\\(\\[\\{【（][^\\)\\]\\}】）]*$kw[^\\)\\]\\}】）]*[\\)\\]\\}】）]', caseSensitive: false);
      if ((reg.hasMatch(title) || reg.hasMatch(artist)) && !versionTags.contains(tag)) {
        versionTags.add(tag);
      }
    }

    recordTag('live', 'live');
    recordTag('现场', 'live');
    recordTag('remix', 'remix');
    recordTag('伴奏', 'instrumental');
    recordTag('instrumental', 'instrumental');
    recordTag('纯音乐', 'instrumental');
    recordTag('acoustic', 'acoustic');
    recordTag('原声', 'acoustic');
    recordTag('demo', 'demo');
    recordTag('翻唱', 'cover');
    recordTag('cover', 'cover');

    if (artist.isEmpty ||
        artist == '未知歌手' ||
        artist == '本地音频' ||
        artist == '海阔音乐' ||
        artist.startsWith('海阔视界')) {
      final sep = RegExp(r'^(.*?)\s*[-_—]\s*(.*)$').firstMatch(title);
      if (sep != null) {
        final p1 = sep.group(1)?.trim() ?? '';
        final p2 = sep.group(2)?.trim() ?? '';
        if (p1.isNotEmpty && p2.isNotEmpty) {
          artist = p1;
          title = p2;
        }
      }
    }

    String stripDecor(String s) => s
        .replaceAll(RegExp(r'[\(\[\{【（].*?[\)\]\}】）]'), ' ')
        .replaceAll(RegExp(r'[,\.!:;?、，。！？]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    final cleanTitle = stripDecor(title);
    final cleanArtist = stripDecor(artist);
    return CleanedTrackMeta(
      cleanTitle: cleanTitle.isNotEmpty ? cleanTitle : title,
      cleanArtist: cleanArtist.isNotEmpty ? cleanArtist : artist,
      versionTags: versionTags,
      isInstrumental: versionTags.contains('instrumental'),
      isLive: versionTags.contains('live'),
    );
  }

  /// Levenshtein 编辑距离
  static int levenshteinDistance(String s1, String s2) {
    final a = s1.toLowerCase().trim();
    final b = s2.toLowerCase().trim();
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;

    var prev = List<int>.generate(a.length + 1, (j) => j);
    var curr = List<int>.filled(a.length + 1, 0);
    for (int i = 1; i <= b.length; i++) {
      curr[0] = i;
      for (int j = 1; j <= a.length; j++) {
        final cost = b.codeUnitAt(i - 1) == a.codeUnitAt(j - 1) ? 0 : 1;
        curr[j] = min(min(prev[j] + 1, curr[j - 1] + 1), prev[j - 1] + cost);
      }
      final tmp = prev;
      prev = curr;
      curr = tmp;
    }
    return prev[a.length];
  }

  /// 归一化文本相似度 (0.0 ~ 1.0)
  static double calculateTextSimilarity(String str1, String str2) {
    final s1 = str1.toLowerCase().trim();
    final s2 = str2.toLowerCase().trim();
    if (s1.isEmpty && s2.isEmpty) return 1.0;
    if (s1.isEmpty || s2.isEmpty) return 0.0;
    if (s1 == s2) return 1.0;

    final maxLen = max(s1.length, s2.length);
    var sim = max(0.0, 1.0 - levenshteinDistance(s1, s2) / maxLen);
    if (s1.contains(s2) || s2.contains(s1)) {
      sim = max(sim, 0.85);
    }
    return sim;
  }

  /// 时长容差阻尼门控因子与硬性封顶线
  static ({double factor, int maxCap}) calculateDurationGating(int? targetSec, int? candidateSec) {
    if (targetSec == null || targetSec <= 0 || candidateSec == null || candidateSec <= 0) {
      return (factor: 0.9, maxCap: 90);
    }
    final diff = (targetSec - candidateSec).abs();
    if (diff <= 2) return (factor: 1.0, maxCap: 100);
    if (diff <= 5) return (factor: 0.95 - (diff - 2) * 0.05, maxCap: 95);
    if (diff <= 10) return (factor: 0.80 - (diff - 5) * 0.06, maxCap: 80);
    if (diff <= 30) return (factor: max(0.25, 0.50 - (diff - 10) * 0.015), maxCap: 55);
    if (diff <= 60) return (factor: max(0.10, 0.25 - (diff - 30) * 0.005), maxCap: 35);
    return (factor: 0.05, maxCap: 20);
  }

  /// 综合加权打分器（文本相似度 + 版本对齐 + 时长阻尼 + 真实唱词否决）
  static LyricCandidate scoreCandidate(
    CleanedTrackMeta targetMeta,
    int? targetDurationSec,
    LyricCandidate candidate,
  ) {
    final titleScore = calculateTextSimilarity(targetMeta.cleanTitle, candidate.title);

    var artistScore = 0.5;
    if (targetMeta.cleanArtist.isNotEmpty && candidate.artist.isNotEmpty) {
      artistScore = calculateTextSimilarity(targetMeta.cleanArtist, candidate.artist);
      final lt = targetMeta.cleanArtist.toLowerCase();
      final lc = candidate.artist.toLowerCase();
      if (lc.contains(lt) || lt.contains(lc)) {
        artistScore = max(artistScore, 0.85);
      }
    }

    final gating = calculateDurationGating(targetDurationSec, candidate.durationSec);
    var bonus = 0.0;
    final candLower = candidate.title.toLowerCase();
    final candHasLive = candLower.contains('live') || candLower.contains('现场');
    final candHasInst = candLower.contains('伴奏') || candLower.contains('instrumental') || candLower.contains('纯音乐');

    if (targetMeta.isLive) {
      bonus += candHasLive ? 0.15 : -0.10;
    } else if (candHasLive) {
      bonus -= 0.25;
    }
    if (targetMeta.isInstrumental) {
      if (candHasInst) bonus += 0.15;
    } else if (candHasInst) {
      bonus -= 0.30;
    }
    bonus += candidate.isSynced ? 0.05 : -0.25;

    final damped = (titleScore * 0.55 + artistScore * 0.45 + bonus) * gating.factor * 100.0;
    final rawLrc = candidate.lyric.trim();
    final isRealLyric = rawLrc.isNotEmpty && hasActualLyricContent(rawLrc);

    int finalScore = 0;
    if (isRealLyric) {
      finalScore = damped.round().clamp(0, gating.maxCap);
    } else if ((targetMeta.isInstrumental || candHasInst) && rawLrc.isNotEmpty) {
      finalScore = damped.round().clamp(0, min(65, gating.maxCap));
    }

    return candidate.copyWith(score: finalScore);
  }
}
