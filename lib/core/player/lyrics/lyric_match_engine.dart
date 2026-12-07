import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:fast_gbk/fast_gbk.dart';
import 'package:path/path.dart' as p;
import '../../database/app_database.dart';
import '../danmaku/danmaku_matcher_utils.dart';
import '../lyric_plugin_provider.dart';
import 'lyric_matcher_cleaner.dart';
import 'lyric_matcher_models.dart';
import 'lyric_online_providers.dart';

/// 高精度多源自动歌词识别与装载聚合引擎 (LyricMatchEngine)
///
/// 全链路流水线（100% 脱机自治与静默容错）：
/// - Stage 0: 有声书/听书保护（长音频章节跳过在线音乐歌词库，避免错配）；
/// - Stage 1: 本地音频同目录同名 `.lrc` 伴生歌词自动探测（兼容 UTF-8 与 GBK 编码）；
/// - Stage 2: SQLite KV 本地记忆缓存（优质高分 >= 80 直接短路秒载）；
/// - Stage 3: 本地已安装海阔歌词插件规则（如《歌词适配》）；
/// - Stage 4: 五源并行召回（LRCLIB / 酷我 / 酷狗 / 网易云 / QQ）+ 时长门控加权打分 + 双轮纯歌名回退。
class LyricMatchEngine {
  static final LyricMatchEngine instance = LyricMatchEngine._();
  LyricMatchEngine._();

  static const String _cachePrefix = 'lyric_match_cache_v1:';

  final List<OnlineLyricProvider> _providers = [
    LrclibLyricProvider(),
    KuwoLyricProvider(),
    KugouLyricProvider(),
    NeteaseLyricProvider(),
    QqLyricProvider(),
  ];

  /// 自动识别并加载当前音轨的最佳同步歌词
  Future<LyricMatchOutcome> autoMatch({
    required String title,
    String artist = '',
    String? album,
    int? durationSec,
    String? mediaUrl,
    bool isAudiobook = false,
    bool bypassCache = false,
    List<OnlineLyricProvider>? providersOverride,
  }) async {
    // Stage 1: 本地音频同目录同名 `.lrc` 伴生歌词（对有声书文稿 LRC 也生效）
    if (mediaUrl != null && mediaUrl.isNotEmpty) {
      final siblingLrc = await tryLoadLocalSiblingLrc(mediaUrl);
      if (siblingLrc != null && siblingLrc.trim().isNotEmpty) {
        return LyricMatchOutcome(
          matched: true,
          lyric: LyricTextSanitizer.sanitizeLrcText(siblingLrc),
          source: 'local_file',
          sourceLabel: '本地伴生歌词',
          score: 100,
        );
      }
    }

    // Stage 0: 有声书/听书保护，避免误配流行歌曲歌词
    if (LyricTextSanitizer.isAudiobookTrack(
      title: title,
      artist: artist,
      durationSec: durationSec,
      explicitAudiobook: isAudiobook,
    )) {
      return const LyricMatchOutcome(
        matched: false,
        lyric: '',
        source: 'audiobook',
        sourceLabel: '有声章节',
        score: 0,
      );
    }

    final cleanMeta = LyricMatcherScorer.cleanTrackMetadata(title, artist);
    if (cleanMeta.cleanTitle.isEmpty || cleanMeta.cleanTitle == '未知音频') {
      return const LyricMatchOutcome(
        matched: false,
        lyric: '',
        source: 'none',
        sourceLabel: '未匹配',
        score: 0,
      );
    }

    // Stage 2: 查本地记忆缓存
    if (!bypassCache) {
      final cached = await _readCache(cleanMeta.cleanTitle, cleanMeta.cleanArtist, durationSec);
      if (cached != null && cached.score >= 80 && LyricMatcherScorer.hasActualLyricContent(cached.lyric)) {
        return cached;
      }
    }

    // Stage 3: 本地已安装海阔歌词插件
    try {
      final pluginRes = await LyricPluginProvider.instance.matchLyric(
        title: cleanMeta.cleanTitle,
        artist: cleanMeta.cleanArtist,
      );
      if (pluginRes != null && LyricMatcherScorer.hasActualLyricContent(pluginRes.content)) {
        final sanitized = LyricTextSanitizer.sanitizeLrcText(pluginRes.content);
        final outcome = LyricMatchOutcome(
          matched: true,
          lyric: sanitized,
          source: 'plugin',
          sourceLabel: pluginRes.sourceLabel,
          score: 92,
        );
        await _writeCache(cleanMeta.cleanTitle, cleanMeta.cleanArtist, durationSec, outcome);
        return outcome;
      }
    } catch (_) {}

    // Stage 4: 多源并行检索 + 时长门控加权打分 + 双轮纯歌名回退（有有效歌词则默认选用排名第一条）
    final scored = await searchCandidates(
      title: title,
      artist: artist,
      album: album,
      durationSec: durationSec,
      providersOverride: providersOverride,
    );
    final outcome = selectBestOutcome(scored);
    if (outcome.matched && outcome.score >= 60) {
      await _writeCache(cleanMeta.cleanTitle, cleanMeta.cleanArtist, durationSec, outcome);
    }
    return outcome;
  }

  /// 从已按得分降序排列的候选中选出第一条可用歌词（优先真实唱词，不因低分整批丢弃）
  static LyricMatchOutcome selectBestOutcome(List<LyricCandidate> scored) {
    if (scored.isEmpty) {
      return const LyricMatchOutcome(
        matched: false,
        lyric: '',
        source: 'none',
        sourceLabel: '未匹配到歌词',
        score: 0,
      );
    }

    final usable = <({LyricCandidate candidate, String sanitized})>[];
    for (final c in scored) {
      if (c.lyric.trim().isEmpty) continue;
      final sanitized = LyricTextSanitizer.sanitizeLrcText(c.lyric).trim();
      if (sanitized.isNotEmpty) {
        usable.add((candidate: c, sanitized: sanitized));
      }
    }

    if (usable.isEmpty) {
      return LyricMatchOutcome(
        matched: false,
        lyric: '',
        source: scored.first.source,
        sourceLabel: '未匹配到歌词',
        score: scored.first.score,
        candidates: scored,
      );
    }

    final chosen = usable.firstWhere(
      (entry) => LyricMatcherScorer.hasActualLyricContent(entry.sanitized),
      orElse: () => usable.first,
    );

    return LyricMatchOutcome(
      matched: true,
      lyric: chosen.sanitized,
      source: chosen.candidate.source,
      sourceLabel: chosen.candidate.sourceLabel,
      score: chosen.candidate.score,
      candidates: scored,
    );
  }

  /// 多源并发搜索全部候选歌词（供手动搜索/切换面板使用）
  Future<List<LyricCandidate>> searchCandidates({
    required String title,
    String artist = '',
    String? album,
    int? durationSec,
    List<OnlineLyricProvider>? providersOverride,
  }) async {
    final cleanedMeta = LyricMatcherScorer.cleanTrackMetadata(title, artist);
    if (cleanedMeta.cleanTitle.isEmpty) return const [];

    final activeProviders = providersOverride ?? _providers;
    final pool = <LyricCandidate>[];
    final round1 = await Future.wait(
      activeProviders.map((p) => p.search(cleanedMeta, durationSec: durationSec, album: album).catchError((_) => <LyricCandidate>[])),
    );
    for (final batch in round1) {
      pool.addAll(batch);
    }

    var scored = _dedupeAndScore(pool, cleanedMeta, durationSec);

    // 双轮回退：首轮带歌手最高分 < 60 时，自动用纯歌名再触发一轮召回
    if ((scored.isEmpty || scored.first.score < 60) && cleanedMeta.cleanArtist.isNotEmpty) {
      final titleOnlyMeta = CleanedTrackMeta(
        cleanTitle: cleanedMeta.cleanTitle,
        cleanArtist: '',
        versionTags: cleanedMeta.versionTags,
        isInstrumental: cleanedMeta.isInstrumental,
        isLive: cleanedMeta.isLive,
      );
      final round2 = await Future.wait(
        activeProviders.map((p) => p.search(titleOnlyMeta, durationSec: durationSec).catchError((_) => <LyricCandidate>[])),
      );
      for (final batch in round2) {
        pool.addAll(batch);
      }
      scored = _dedupeAndScore(pool, cleanedMeta, durationSec);
    }
    return scored;
  }

  /// 读取本地 `.lrc` 文件（自动兼容 UTF-8 与 GBK 编码）
  static Future<String?> readLrcFileWithEncodingFallback(String filePathOrUri) async {
    try {
      final localPath = DanmakuMatcherUtils.normalizeLocalPath(filePathOrUri);
      final file = File(localPath);
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) return null;
      try {
        return utf8.decode(bytes);
      } catch (_) {
        return gbk.decode(bytes);
      }
    } catch (_) {
      return null;
    }
  }

  /// 自动探测本地音频同目录同名 `.lrc` 伴生歌词文件
  static Future<String?> tryLoadLocalSiblingLrc(String audioPathOrUri) async {
    if (!DanmakuMatcherUtils.isLocalFilePath(audioPathOrUri)) return null;
    try {
      final localPath = DanmakuMatcherUtils.normalizeLocalPath(audioPathOrUri);
      final dir = p.dirname(localPath);
      final stem = p.basenameWithoutExtension(localPath);
      if (stem.isEmpty) return null;
      for (final ext in const ['.lrc', '.LRC', '.txt']) {
        final candidatePath = p.join(dir, '$stem$ext');
        if (await File(candidatePath).exists()) {
          final content = await readLrcFileWithEncodingFallback(candidatePath);
          if (content != null && RegExp(r'\[\d{1,}:\d{2}').hasMatch(content)) {
            return content;
          }
        }
      }
    } catch (_) {}
    return null;
  }

  /// 保存用户手动选定的歌词到本地缓存
  Future<void> saveManualSelection({
    required String title,
    String artist = '',
    int? durationSec,
    required String lyric,
    required String source,
    required String sourceLabel,
  }) async {
    final cleaned = LyricMatcherScorer.cleanTrackMetadata(title, artist);
    await _writeCache(
      cleaned.cleanTitle,
      cleaned.cleanArtist,
      durationSec,
      LyricMatchOutcome(
        matched: true,
        lyric: LyricTextSanitizer.sanitizeLrcText(lyric),
        source: source,
        sourceLabel: sourceLabel,
        score: 99,
      ),
    );
  }

  List<LyricCandidate> _dedupeAndScore(
    List<LyricCandidate> rawPool,
    CleanedTrackMeta meta,
    int? durationSec,
  ) {
    final seen = <String>{};
    final out = <LyricCandidate>[];
    for (final c in rawPool) {
      if (seen.add(c.id)) {
        out.add(LyricMatcherScorer.scoreCandidate(meta, durationSec, c));
      }
    }
    out.sort((a, b) => b.score.compareTo(a.score));
    return out;
  }

  String _cacheKey(String title, String artist, int? durationSec) {
    final bucket = (durationSec != null && durationSec > 0) ? (durationSec ~/ 5) : 0;
    final raw = '${title.toLowerCase()}|${artist.toLowerCase()}|$bucket';
    return '$_cachePrefix${md5.convert(utf8.encode(raw)).toString()}';
  }

  Future<LyricMatchOutcome?> _readCache(String title, String artist, int? durationSec) async {
    try {
      final raw = await AppDatabase.instance.getVar(_cacheKey(title, artist, durationSec));
      if (raw == null || raw.isEmpty) return null;
      final map = jsonDecode(raw);
      if (map is! Map) return null;
      final lyric = map['lyric']?.toString() ?? '';
      if (lyric.isEmpty) return null;
      return LyricMatchOutcome(
        matched: true,
        lyric: lyric,
        source: map['source']?.toString() ?? 'cache',
        sourceLabel: '${map['sourceLabel'] ?? '在线匹配'} (缓存)',
        score: (map['score'] is num) ? (map['score'] as num).toInt() : 85,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeCache(String title, String artist, int? durationSec, LyricMatchOutcome outcome) async {
    try {
      await AppDatabase.instance.putVar(
        _cacheKey(title, artist, durationSec),
        jsonEncode({
          'lyric': outcome.lyric,
          'source': outcome.source,
          'sourceLabel': outcome.sourceLabel,
          'score': outcome.score,
          'updatedAtMs': DateTime.now().millisecondsSinceEpoch,
        }),
      );
    } catch (_) {}
  }
}
