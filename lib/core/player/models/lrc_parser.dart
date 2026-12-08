import 'dart:math';
import 'lyric_line.dart';
import 'audio_metadata_cleaner.dart';
import '../lyrics/lyric_matcher_models.dart';

/// 工业级高兼容 LRC 歌词解析引擎（支持 [offset:ms] 标签、多时间戳展开与广告行净化）
class LrcParser {
  LrcParser._();

  static final RegExp _timeTagRegex = RegExp(
    r'\[(\d{1,}):(\d{2})(?:[.:](\d{1,4}))?(?:[+-]\d+)?\]',
  );
  static final RegExp _offsetTagRegex = RegExp(
    r'^\[offset\s*:\s*([+-]?\d+)\s*\]$',
    caseSensitive: false,
  );
  static final RegExp _wordTokenRegex = RegExp(r'<(\d+),(\d+)>([^<]*)');
  static final RegExp _wordDetectRegex = RegExp(r'<\d+,\d+>');

  static ({String plainText, List<LyricWordToken> words}) _parseWordTokens(String raw) {
    if (!_wordDetectRegex.hasMatch(raw)) {
      return (plainText: raw.trim(), words: const []);
    }
    final words = <LyricWordToken>[];
    final buf = StringBuffer();
    for (final m in _wordTokenRegex.allMatches(raw)) {
      final startMs = int.tryParse(m.group(1) ?? '0') ?? 0;
      final durationMs = int.tryParse(m.group(2) ?? '0') ?? 0;
      final token = m.group(3) ?? '';
      if (token.isNotEmpty) {
        buf.write(token);
        words.add(LyricWordToken(startMs: startMs, durationMs: durationMs, text: token));
      }
    }
    final plain = buf.toString().trim();
    return (
      plainText: plain.isNotEmpty ? plain : raw.replaceAll(_wordDetectRegex, '').trim(),
      words: words,
    );
  }

  /// 解析 LRC 纯文本为时间升序的 LyricLine 列表（支持逐字时间戳与双语扩展行归并）
  static List<LyricLine> parse(
    String? lrcText, {
    bool filterMeta = false,
    List<String> extendedLyrics = const [],
  }) {
    if (lrcText == null || lrcText.trim().isEmpty) return const [];
    final sanitized = LyricTextSanitizer.sanitizeLrcText(lrcText);
    final lines = sanitized.split(RegExp(r'\r?\n'));
    final Map<int, LyricLine> byMs = {};
    int globalOffsetMs = 0;

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      final offsetMatch = _offsetTagRegex.firstMatch(line);
      if (offsetMatch != null) {
        globalOffsetMs = int.tryParse(offsetMatch.group(1) ?? '0') ?? 0;
        continue;
      }

      final matches = _timeTagRegex.allMatches(line).toList();
      if (matches.isEmpty) continue;

      final rawBody = line.replaceAll(_timeTagRegex, '').trim();
      if (rawBody.isEmpty) continue;

      final parsedWords = _parseWordTokens(rawBody);
      final text = AudioMetadataCleaner.cleanTitle(parsedWords.plainText);
      if (text.isEmpty || text == '未知音频') continue;
      if (filterMeta && isLyricMetaText(text)) continue;

      for (final match in matches) {
        final minVal = int.tryParse(match.group(1) ?? '0') ?? 0;
        final secVal = int.tryParse(match.group(2) ?? '0') ?? 0;
        final msStr = match.group(3) ?? '0';
        final msVal = int.tryParse(msStr.padRight(3, '0').substring(0, 3)) ?? 0;

        final totalMs = max(0, (minVal * 60 + secVal) * 1000 + msVal + globalOffsetMs);
        final existing = byMs[totalMs];
        if (existing != null) {
          byMs[totalMs] = existing.copyWith(extendedLyrics: [...existing.extendedLyrics, text]);
        } else {
          byMs[totalMs] = LyricLine(
            time: Duration(milliseconds: totalMs),
            text: text,
            words: parsedWords.words,
          );
        }
      }
    }

    for (final extRaw in extendedLyrics) {
      if (extRaw.trim().isEmpty) continue;
      for (final rawLine in extRaw.split(RegExp(r'\r?\n'))) {
        final line = rawLine.trim();
        if (line.isEmpty) continue;
        final matches = _timeTagRegex.allMatches(line).toList();
        if (matches.isEmpty) continue;
        final extText = line.replaceAll(_timeTagRegex, '').replaceAll(_wordDetectRegex, '').trim();
        if (extText.isEmpty || extText == '//') continue;
        for (final match in matches) {
          final minVal = int.tryParse(match.group(1) ?? '0') ?? 0;
          final secVal = int.tryParse(match.group(2) ?? '0') ?? 0;
          final msStr = match.group(3) ?? '0';
          final msVal = int.tryParse(msStr.padRight(3, '0').substring(0, 3)) ?? 0;
          final totalMs = max(0, (minVal * 60 + secVal) * 1000 + msVal + globalOffsetMs);
          final target = byMs[totalMs];
          if (target != null) {
            byMs[totalMs] = target.copyWith(extendedLyrics: [...target.extendedLyrics, extText]);
          }
        }
      }
    }

    final result = byMs.values.toList()..sort((a, b) => a.time.compareTo(b.time));
    return result;
  }

  /// 二分查找定位当前播放时间点对应的高亮歌词索引
  static int findIndexAt(
    List<LyricLine> lyrics,
    Duration position, {
    int offsetMs = 0,
  }) {
    if (lyrics.isEmpty) return -1;
    final effectiveMs = position.inMilliseconds + offsetMs;
    if (effectiveMs < lyrics.first.timeMs) return -1;
    if (effectiveMs >= lyrics.last.timeMs) return lyrics.length - 1;

    int low = 0;
    int high = lyrics.length - 1;
    int ans = 0;

    while (low <= high) {
      final mid = (low + high) ~/ 2;
      if (lyrics[mid].timeMs <= effectiveMs) {
        ans = mid;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    return ans;
  }
}
