import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import '../../domain/models/rule.dart';
import '../engine/hiker_reader_chapter_loader.dart';

/// 小说章节离线打包下载执行器（支持断点跳过已缓存章节，落盘为章节目录 + `book.txt` / `chapters.json`）
class DownloadNovelExecutor {
  DownloadNovelExecutor._();

  static Future<({String localPath, int totalBytes})> executeChapters({
    required Directory taskDir,
    required List<Map<String, dynamic>> chapters,
    required HikerRule? rule,
    required String? detailUrl,
    required CancelToken cancelToken,
    required Future<void> Function(double progress, int totalBytes) onProgress,
    int startIndex = 0,
    int? maxCount,
  }) async {
    if (chapters.isEmpty) {
      throw Exception('没有可缓存的小说章节');
    }
    final loader = HikerReaderChapterLoader();
    final endIndex = maxCount == null
        ? chapters.length
        : (startIndex + maxCount).clamp(startIndex, chapters.length);
    final total = (endIndex - startIndex).clamp(1, chapters.length);

    final List<Map<String, dynamic>> savedChapters = [];
    int totalBytes = 0;

    try {
      for (int offset = 0; offset < total; offset++) {
        if (cancelToken.isCancelled) break;
        final idx = startIndex + offset;
        final ch = chapters[idx];
        final title = ch['title']?.toString() ?? '第${idx + 1}章';
        final rawUrl = (ch['url'] ?? '').toString();
        final fileName = 'ch_${idx.toString().padLeft(5, '0')}.txt';
        final chFile = File(p.join(taskDir.path, fileName));

        String content = '';
        if (await chFile.exists() && await chFile.length() > 0) {
          content = await chFile.readAsString();
        } else {
          final preContent = ch['content']?.toString();
          if (preContent != null && preContent.trim().isNotEmpty) {
            content = preContent;
          } else if (rule != null && rawUrl.isNotEmpty) {
            try {
              final items = await loader.load(
                rule: rule,
                url: rawUrl,
                title: title,
                detailUrl: detailUrl,
                extra: Map<String, dynamic>.from(ch['extra'] as Map? ?? const {}),
              );
              content = items
                  .map((e) => e.title.trim().isNotEmpty ? e.title : (e.desc ?? ''))
                  .where((s) => s.trim().isNotEmpty)
                  .join('\n\n');
            } catch (_) {}
          }
          if (content.trim().isNotEmpty) {
            await chFile.writeAsString(content, flush: true);
          }
        }

        if (content.trim().isNotEmpty) {
          totalBytes += await chFile.length();
          savedChapters.add({
            'index': idx,
            'title': title,
            'file': fileName,
          });
        }
        await onProgress(((offset + 1) / total).clamp(0.0, 0.99), totalBytes);
      }
    } finally {
      loader.dispose();
    }

    if (savedChapters.isEmpty) {
      throw Exception('未能抓取到有效小说正文内容');
    }

    final bookFile = File(p.join(taskDir.path, 'book.txt'));
    final sink = bookFile.openWrite();
    try {
      for (final ch in savedChapters) {
        final f = File(p.join(taskDir.path, ch['file'] as String));
        if (await f.exists()) {
          sink.writeln(ch['title']);
          sink.writeln();
          sink.writeln(await f.readAsString());
          sink.writeln('\n');
        }
      }
      await sink.flush();
    } finally {
      await sink.close();
    }

    final manifest = File(p.join(taskDir.path, 'chapters.json'));
    await manifest.writeAsString(jsonEncode(savedChapters), flush: true);
    final bookSize = await bookFile.exists() ? await bookFile.length() : totalBytes;
    return (localPath: bookFile.path, totalBytes: bookSize);
  }
}
