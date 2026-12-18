/// 有声小说 / 评书文稿元信息解析与段落时间轴生成器（与 Web 端 audiobook.ts 同构）
class AudiobookParsedMeta {
  final bool isAudiobook;
  final String bookName;
  final String chapterTitle;
  final int? chapterNumber;
  final String speakerOrAuthor;

  const AudiobookParsedMeta({
    required this.isAudiobook,
    required this.bookName,
    required this.chapterTitle,
    this.chapterNumber,
    this.speakerOrAuthor = '',
  });
}

class AudiobookTranscriptHelper {
  AudiobookTranscriptHelper._();

  static final RegExp _chapterPattern = RegExp(
    r'(.*?)\s*[-_—\s]?\s*(第\s*([0-9一二三四五六七八九十百千]+)\s*[章节回集期话讲部]\s*.*)$',
    caseSensitive: false,
  );
  static final RegExp _kwPattern = RegExp(
    r'(有声书|有声小说|听书|评书|相声|广播剧|播客|演播|单田芳|刘兰芳|袁阔成|郭德纲)',
    caseSensitive: false,
  );

  /// 从章回标题中识别书名、章节号与主播信息
  static AudiobookParsedMeta parseAudiobookMeta(String title, {String artist = ''}) {
    final t = title.trim();
    final a = artist.trim();
    final match = _chapterPattern.firstMatch(t);
    if (match != null) {
      final rawBook = (match.group(1) ?? '').replaceAll(RegExp(r'[《》【】\[\]]'), '').trim();
      final chapterTitle = (match.group(2) ?? t).trim();
      final rawNum = match.group(3) ?? '';
      return AudiobookParsedMeta(
        isAudiobook: true,
        bookName: rawBook.isNotEmpty ? rawBook : '有声读物',
        chapterTitle: chapterTitle,
        chapterNumber: int.tryParse(rawNum),
        speakerOrAuthor: a,
      );
    }

    return AudiobookParsedMeta(
      isAudiobook: _kwPattern.hasMatch('$t $a'),
      bookName: t,
      chapterTitle: t,
      speakerOrAuthor: a,
    );
  }

  /// 将纯文本小说正文依据章节总时长按段落字数比例映射为带 `[mm:ss.cc]` 时间戳的同步文稿
  static String convertTextToSyncedTranscript(String rawText, int durationSec) {
    if (rawText.trim().isEmpty) return '';
    final paragraphs = rawText
        .split(RegExp(r'\n+'))
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .toList(growable: false);
    if (paragraphs.isEmpty) return '';

    final effectiveDuration =
        durationSec > 0 ? durationSec.toDouble() : paragraphs.length * 10.0;
    final totalLength = paragraphs.fold<int>(0, (acc, p) => acc + p.length);

    var currentTime = 0.0;
    final lines = <String>[];
    for (final p in paragraphs) {
      final ratio = totalLength > 0 ? p.length / totalLength : 1 / paragraphs.length;
      final span = (ratio * effectiveDuration).clamp(2.0, effectiveDuration);

      final totalSecs = currentTime.floor();
      final m = (totalSecs ~/ 60).toString().padLeft(2, '0');
      final s = (totalSecs % 60).toString().padLeft(2, '0');
      final cs = (((currentTime - totalSecs) * 100).floor().clamp(0, 99)).toString().padLeft(2, '0');
      lines.add('[$m:$s.$cs] $p');
      currentTime += span;
    }
    return lines.join('\n');
  }
}
