import 'lyric_line.dart';
import 'audio_metadata_cleaner.dart';

/// 工业级高兼容 LRC 歌词解析引擎
class LrcParser {
  LrcParser._();

  static final RegExp _timeTagRegex = RegExp(
    r'\[(\d{1,}):(\d{2})(?:[.:](\d{1,4}))?(?:[+-]\d+)?\]',
  );

  /// 解析 LRC 纯文本为时间升序的 LyricLine 列表
  static List<LyricLine> parse(String? lrcText, {bool filterMeta = false}) {
    if (lrcText == null || lrcText.trim().isEmpty) return const [];
    final lines = lrcText.split('\n');
    final List<LyricLine> result = [];

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      final matches = _timeTagRegex.allMatches(line).toList();
      if (matches.isEmpty) continue;

      final rawText = line.replaceAll(_timeTagRegex, '').trim();
      if (rawText.isEmpty) continue;
      
      // 深度清洗歌词行内嵌 HTML 与连续引号
      final text = AudioMetadataCleaner.cleanTitle(rawText);
      if (text.isEmpty) continue;
      if (filterMeta && isLyricMetaText(text)) continue;

      for (final match in matches) {
        final min = int.tryParse(match.group(1) ?? '0') ?? 0;
        final sec = int.tryParse(match.group(2) ?? '0') ?? 0;
        final msStr = match.group(3) ?? '0';
        final ms = int.tryParse(msStr.padRight(3, '0').substring(0, 3)) ?? 0;

        final duration = Duration(
          minutes: min,
          seconds: sec,
          milliseconds: ms,
        );

        result.add(LyricLine(time: duration, text: text));
      }
    }

    // 严格按发音时间戳升序排序
    result.sort((a, b) => a.time.compareTo(b.time));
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
