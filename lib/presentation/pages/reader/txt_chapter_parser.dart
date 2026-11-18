import 'dart:convert';
import 'dart:io';
import '../../../core/network/http_client.dart';

/// Txt 文本章节实体
class TxtChapter {
  final int index;
  final String title;
  final int startOffset;
  final int endOffset;
  final String content;

  TxtChapter({
    required this.index,
    required this.title,
    required this.startOffset,
    required this.endOffset,
    required this.content,
  });
}

/// Txt 大文本安全解码与正则智能分章引擎
class TxtChapterParser {
  TxtChapterParser._();

  static final RegExp _chapterRegex = RegExp(
    r'(?:^|\r?\n)\s*(第[0-9一二三四五六七八九十百千万零两]+[章回节卷集部篇幕话][^\r\n]{0,35})',
    multiLine: true,
  );

  /// 智能探测并解码文本字节流 (UTF-8 优先，宽松降级防崩溃)
  static String decodeBytesSafely(List<int> bytes) {
    try {
      final utf8Str = utf8.decode(bytes);
      if (!utf8Str.contains('\uFFFD')) return utf8Str;
    } catch (_) {}

    try {
      return utf8.decode(bytes, allowMalformed: true);
    } catch (_) {
      return String.fromCharCodes(bytes);
    }
  }

  /// 从初始文本、本地路径或网络 URL 加载完整正文
  static Future<String> loadTextSource({
    String? initialText,
    String? filePath,
    String? url,
  }) async {
    String rawText = initialText ?? '';

    if (rawText.isEmpty && filePath != null && filePath.isNotEmpty) {
      final file = File(filePath);
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        rawText = decodeBytesSafely(bytes);
      } else {
        throw Exception('本地文本文件不存在: $filePath');
      }
    } else if (rawText.isEmpty && url != null && url.isNotEmpty) {
      rawText = await AppHttpClient.instance.fetchText(url, timeoutMs: 15000);
    }

    if (rawText.isEmpty) {
      throw Exception('读取到的文本内容为空');
    }
    return rawText;
  }

  /// 正则智能扫描章节目录；未匹配到章节标题时按每 5000 字自动切片
  static List<TxtChapter> splitChapters(String text) {
    final matches = _chapterRegex.allMatches(text).toList();
    final List<TxtChapter> chList = [];

    if (matches.isEmpty) {
      const int chunkSize = 5000;
      final int chunkCount = (text.length / chunkSize).ceil();
      for (int i = 0; i < chunkCount; i++) {
        final int start = i * chunkSize;
        final int end = ((i + 1) * chunkSize).clamp(0, text.length);
        chList.add(TxtChapter(
          index: i,
          title: '第 ${i + 1} 部分',
          startOffset: start,
          endOffset: end,
          content: text.substring(start, end).trim(),
        ));
      }
      return chList;
    }

    if (matches.first.start > 50) {
      chList.add(TxtChapter(
        index: 0,
        title: '序言 / 引子',
        startOffset: 0,
        endOffset: matches.first.start,
        content: text.substring(0, matches.first.start).trim(),
      ));
    }

    for (int i = 0; i < matches.length; i++) {
      final m = matches[i];
      final title = m.group(1)?.trim() ?? '第 ${i + 1} 章';
      final start = m.start;
      final end = (i + 1 < matches.length) ? matches[i + 1].start : text.length;
      chList.add(TxtChapter(
        index: chList.length,
        title: title,
        startOffset: start,
        endOffset: end,
        content: text.substring(start, end).trim(),
      ));
    }
    return chList;
  }
}
