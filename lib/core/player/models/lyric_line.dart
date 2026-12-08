/// 逐字歌词时间片实体（卡拉 OK 模式）
class LyricWordToken {
  final int startMs;
  final int durationMs;
  final String text;

  const LyricWordToken({
    required this.startMs,
    required this.durationMs,
    required this.text,
  });
}

/// LRC 歌词行数据实体
class LyricLine {
  final Duration time;
  final String text;
  final List<LyricWordToken> words;
  final List<String> extendedLyrics;

  const LyricLine({
    required this.time,
    required this.text,
    this.words = const [],
    this.extendedLyrics = const [],
  });

  int get timeMs => time.inMilliseconds;
  double get timeSeconds => time.inMilliseconds / 1000.0;

  LyricLine copyWith({
    Duration? time,
    String? text,
    List<LyricWordToken>? words,
    List<String>? extendedLyrics,
  }) {
    return LyricLine(
      time: time ?? this.time,
      text: text ?? this.text,
      words: words ?? this.words,
      extendedLyrics: extendedLyrics ?? this.extendedLyrics,
    );
  }

  @override
  String toString() => '[${time.inMinutes}:${(time.inSeconds % 60).toString().padLeft(2, '0')}] $text';
}

/// 判断文本是否为作词、作曲、出品等歌曲元信息
bool isLyricMetaText(String? text) {
  if (text == null || text.trim().isEmpty) return false;
  final t = text.trim();
  final metaRegex = RegExp(
    r'^(作\s*词|作\s*曲|编\s*曲|制\s*作|配\s*唱|演\s*唱|混\s*音|录\s*音|母\s*带|监\s*制|企\s*划|出\s*品|发\s*行|原\s*唱|填\s*词|谱\s*曲|音\s*频\s*编\s*辑|音\s*乐\s*总\s*监|动\s*画\s*出\s*品|营\s*销|商\s*务|词\s*[:：]|曲\s*[:：]|词\s*Lyricist|曲\s*Composer|编曲\s*Arranger|制作人\s*Producer|录音\s*Recording|混音\s*Mixing|母带\s*Mastering|OP\s*[:：]|SP\s*[:：]|by:|offset:|ti:|ar:|al:)',
    caseSensitive: false,
  );
  return metaRegex.hasMatch(t);
}

/// 判断歌词文本是否仅为单行占位提示
bool isPlaceholderLyric(String? text) {
  if (text == null || text.trim().isEmpty) return true;
  final lines = text.trim().split('\n').where((l) => l.trim().isNotEmpty).toList();
  if (lines.length <= 1) {
    if (lines.isEmpty) return true;
    final l = lines.first;
    return l.contains('🎵') || l.contains('暂无滚动歌词') || l.contains('请欣赏') || l.contains('外部载入');
  }
  return false;
}
