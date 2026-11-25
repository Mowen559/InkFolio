import 'dart:convert';
import 'package:fast_gbk/fast_gbk.dart';

/// Txt 文本章节实体
class TxtChapter {
  final int index;
  final String title;
  final int startOffset;
  final int endOffset;
  final String content;

  const TxtChapter({
    required this.index,
    required this.title,
    required this.startOffset,
    required this.endOffset,
    required this.content,
  });
}

/// TXT 编码智能识别（UTF-8 / UTF-16 BOM / GBK & GB18030 防乱码）与高速分章引擎
class TxtContentProcessor {
  TxtContentProcessor._();

  static final RegExp _chapterRegex = RegExp(
    r'(?:^|\r?\n)[ \t　]*((?:第[0-9一二三四五六七八九十百千万零两〇]+[章回节卷集部篇幕话]|Chapter\s+\d+|楔子|序章|序言|引子|尾声|番外)[^\r\n]{0,42})',
    multiLine: true,
    caseSensitive: false,
  );

  /// 智能无乱码字节解码：UTF-8 BOM -> UTF-16LE/BE BOM -> 严格 UTF-8 -> fast_gbk -> 宽松兜底
  static String decodeBytesSmart(List<int> bytes) {
    if (bytes.isEmpty) return '';

    // 1. UTF-8 BOM (EF BB BF)
    if (bytes.length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF) {
      return utf8.decode(bytes.sublist(3), allowMalformed: true);
    }

    // 2. UTF-16LE BOM (FF FE)
    if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
      return _decodeUtf16(bytes.sublist(2), littleEndian: true);
    }

    // 3. UTF-16BE BOM (FE FF)
    if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
      return _decodeUtf16(bytes.sublist(2), littleEndian: false);
    }

    // 4. 严格 UTF-8 校验（若存在非法多字节序列则抛出 FormatException 转入 GBK 解码）
    try {
      final strictUtf8 = utf8.decode(bytes, allowMalformed: false);
      if (!strictUtf8.contains('\uFFFD')) {
        return strictUtf8;
      }
    } catch (_) {}

    // 5. 中文旧版电子书主流编码 GBK / GB2312 / GB18030 解码
    try {
      final gbkDecoded = gbk.decode(bytes);
      if (gbkDecoded.isNotEmpty) {
        return gbkDecoded;
      }
    } catch (_) {}

    // 6. 最终宽松兜底
    return utf8.decode(bytes, allowMalformed: true);
  }

  static String _decodeUtf16(List<int> body, {required bool littleEndian}) {
    final evenLen = body.length & ~1;
    final units = List<int>.generate(evenLen ~/ 2, (i) {
      final b0 = body[i * 2];
      final b1 = body[i * 2 + 1];
      return littleEndian ? (b0 | (b1 << 8)) : ((b0 << 8) | b1);
    });
    return String.fromCharCodes(units);
  }

  /// 智能正则扫描目录与固定字数兜底切片
  static List<TxtChapter> splitChapters(String rawText, {int fallbackChunkSize = 5000}) {
    final text = rawText.replaceAll('\r\n', '\n');
    if (text.trim().isEmpty) return const [];

    final matches = _chapterRegex.allMatches(text).toList();
    final chapters = <TxtChapter>[];

    if (matches.isEmpty) {
      final chunkCount = (text.length / fallbackChunkSize).ceil();
      for (var i = 0; i < chunkCount; i++) {
        final start = i * fallbackChunkSize;
        final end = ((i + 1) * fallbackChunkSize).clamp(0, text.length);
        chapters.add(TxtChapter(
          index: i,
          title: '第 ${i + 1} 部分',
          startOffset: start,
          endOffset: end,
          content: text.substring(start, end).trim(),
        ));
      }
      return chapters;
    }

    if (matches.first.start > 50) {
      final intro = text.substring(0, matches.first.start).trim();
      if (intro.isNotEmpty) {
        chapters.add(TxtChapter(
          index: 0,
          title: '序言 / 引子',
          startOffset: 0,
          endOffset: matches.first.start,
          content: intro,
        ));
      }
    }

    for (var i = 0; i < matches.length; i++) {
      final m = matches[i];
      final title = (m.group(1) ?? '').trim();
      final start = m.start;
      final end = (i + 1 < matches.length) ? matches[i + 1].start : text.length;
      final body = text.substring(start, end).trim();
      final strippedBody = body.startsWith(title) ? body.substring(title.length).trim() : body;
      chapters.add(TxtChapter(
        index: chapters.length,
        title: title.isNotEmpty ? title : '第 ${i + 1} 章',
        startOffset: start,
        endOffset: end,
        content: strippedBody.isNotEmpty ? strippedBody : body,
      ));
    }
    return chapters;
  }

  /// 目录关键字过滤
  static List<TxtChapter> filterChapters(List<TxtChapter> chapters, String keyword) {
    final q = keyword.trim().toLowerCase();
    if (q.isEmpty) return chapters;
    return chapters.where((c) => c.title.toLowerCase().contains(q)).toList();
  }

  /// 将章节正文切分为适合语音合成引擎逐句朗读的段落序列
  static List<String> splitForTtsSegments(String title, String content) {
    final out = <String>[];
    if (title.trim().isNotEmpty) out.add(title.trim());
    for (final line in content.split(RegExp(r'\n+'))) {
      final clean = line.trim();
      if (clean.isEmpty) continue;
      if (clean.length <= 160) {
        out.add(clean);
      } else {
        for (final sentence in clean.split(RegExp(r'(?<=[。！？；!?;])'))) {
          final s = sentence.trim();
          if (s.isNotEmpty) out.add(s);
        }
      }
    }
    return out;
  }
}
