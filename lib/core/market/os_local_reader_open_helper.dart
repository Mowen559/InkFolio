import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import '../reader/txt_content_processor.dart';
import '../toolkits/tvbox_live_parser.dart';

/// 本地解析出来的阅读章节载荷
class LocalBookPayload {
  final String bookTitle;
  final List<Map<String, dynamic>> chapters;

  const LocalBookPayload({required this.bookTitle, required this.chapters});
}

/// 本地解析出来的漫画图片包载荷
class LocalComicPayload {
  final String comicTitle;
  final List<String> imagePaths;

  const LocalComicPayload({required this.comicTitle, required this.imagePaths});
}

/// 操作系统「打开方式」本地书籍（TXT / EPUB）与漫画（CBZ）轻量解包器（复用 TxtContentProcessor）
class OsLocalReaderOpenHelper {
  OsLocalReaderOpenHelper._();

  static const int _maxBookBytes = 32 * 1024 * 1024; // 32MB 防 OOM 护栏
  static const int _maxComicEntryBytes = 200 * 1024 * 1024;
  static const Set<String> _imageExts = {'.jpg', '.jpeg', '.png', '.webp', '.gif', '.bmp'};

  static bool looksLikeTxtNovel(String rawText) {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) return false;
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      try {
        jsonDecode(trimmed);
        return false;
      } catch (_) {}
    }
    if (trimmed.startsWith('#EXTM3U') || TvBoxLiveParser.parseLivePlaylistText(trimmed).isNotEmpty) {
      return false;
    }
    if (trimmed.startsWith('hiker://') || trimmed.contains('"ruleOrder"') || trimmed.contains('"find_rule"')) {
      return false;
    }
    return true;
  }

  static Future<LocalBookPayload?> parseTxtFile(String filePath) async {
    final file = File(filePath);
    if (!await file.exists()) return null;
    final len = await file.length();
    final readLen = math.min(len, _maxBookBytes);
    final raf = await file.open();
    final bytes = await raf.read(readLen);
    await raf.close();
    final text = TxtContentProcessor.decodeBytesSmart(bytes);
    if (!looksLikeTxtNovel(text)) return null;
    final chapters = TxtContentProcessor.splitChapters(text);
    final maps = chapters
        .map((c) => <String, dynamic>{
              'title': c.title,
              'content': c.content,
              'url': 'local://txt/${c.index}',
            })
        .toList();
    return LocalBookPayload(
      bookTitle: p.basenameWithoutExtension(filePath),
      chapters: maps.isEmpty
          ? [
              {'title': p.basenameWithoutExtension(filePath), 'content': text, 'url': 'local://txt/0'}
            ]
          : maps,
    );
  }

  static Future<LocalBookPayload?> parseEpubFile(String filePath) async {
    final file = File(filePath);
    if (!await file.exists()) return null;
    final bytes = await file.readAsBytes();
    final archive = ZipDecoder().decodeBytes(bytes);
    final byPath = <String, ArchiveFile>{};
    for (final f in archive.files) {
      if (f.isFile) byPath[f.name.replaceAll('\\', '/')] = f;
    }

    String opfPath = '';
    final containerFile = byPath['META-INF/container.xml'];
    if (containerFile != null) {
      final xmlText = utf8.decode(containerFile.content as List<int>, allowMalformed: true);
      final m = RegExp(r'''full-path\s*=\s*["']([^"']+)["']''', caseSensitive: false).firstMatch(xmlText);
      opfPath = (m?.group(1) ?? '').replaceAll('\\', '/');
    }
    if (opfPath.isEmpty) {
      opfPath = byPath.keys.firstWhere((k) => k.toLowerCase().endsWith('.opf'), orElse: () => '');
    }

    var bookTitle = p.basenameWithoutExtension(filePath);
    final orderedHrefs = <String>[];
    if (opfPath.isNotEmpty && byPath.containsKey(opfPath)) {
      final opfDir = p.posix.dirname(opfPath);
      final opfXml = utf8.decode(byPath[opfPath]!.content as List<int>, allowMalformed: true);
      final titleMatch = RegExp(r'<(?:\w+:)?title[^>]*>(.*?)</(?:\w+:)?title>', caseSensitive: false, dotAll: true)
          .firstMatch(opfXml);
      final rawTitle = (titleMatch?.group(1) ?? '').replaceAll(RegExp(r'<[^>]+>'), '').trim();
      if (rawTitle.isNotEmpty) bookTitle = rawTitle;

      final manifest = <String, String>{};
      for (final m in RegExp(r'<item\b([^>]*)>', caseSensitive: false).allMatches(opfXml)) {
        final attrs = m.group(1) ?? '';
        final id = RegExp(r'''\bid\s*=\s*["']([^"']+)["']''', caseSensitive: false).firstMatch(attrs)?.group(1) ?? '';
        final href =
            RegExp(r'''\bhref\s*=\s*["']([^"']+)["']''', caseSensitive: false).firstMatch(attrs)?.group(1) ?? '';
        if (id.isNotEmpty && href.isNotEmpty) {
          final joined = (opfDir == '.' || opfDir.isEmpty) ? href : p.posix.normalize(p.posix.join(opfDir, href));
          manifest[id] = joined;
        }
      }
      for (final m in RegExp(r'<itemref\b([^>]*)>', caseSensitive: false).allMatches(opfXml)) {
        final attrs = m.group(1) ?? '';
        final idref =
            RegExp(r'''\bidref\s*=\s*["']([^"']+)["']''', caseSensitive: false).firstMatch(attrs)?.group(1) ?? '';
        final resolved = manifest[idref];
        if (resolved != null) orderedHrefs.add(resolved);
      }
    }

    if (orderedHrefs.isEmpty) {
      orderedHrefs.addAll(
        byPath.keys.where((k) => k.toLowerCase().endsWith('.xhtml') || k.toLowerCase().endsWith('.html')).toList()..sort(),
      );
    }

    final chapters = <Map<String, dynamic>>[];
    for (var i = 0; i < orderedHrefs.length; i++) {
      final entry = byPath[orderedHrefs[i]];
      if (entry == null) continue;
      final html = utf8.decode(entry.content as List<int>, allowMalformed: true);
      final plain = _stripHtml(html);
      if (plain.trim().isEmpty) continue;
      final title = _extractHtmlTitle(html) ?? '第 ${chapters.length + 1} 章';
      chapters.add({'title': title, 'content': plain, 'url': 'local://epub/${chapters.length}'});
    }
    if (chapters.isEmpty) return null;
    return LocalBookPayload(bookTitle: bookTitle, chapters: chapters);
  }

  static Future<LocalComicPayload?> extractCbzFile(String filePath, {String? cacheRootOverride}) async {
    final file = File(filePath);
    if (!await file.exists()) return null;
    final bytes = await file.readAsBytes();
    final archive = ZipDecoder().decodeBytes(bytes);
    final imgEntries = archive.files.where((f) {
      if (!f.isFile) return false;
      final lower = f.name.toLowerCase();
      return _imageExts.any(lower.endsWith) && !lower.contains('__macosx');
    }).toList()
      ..sort((a, b) => _naturalCompare(a.name, b.name));
    if (imgEntries.isEmpty) return null;

    final hash = md5.convert(utf8.encode(filePath)).toString().substring(0, 12);
    final baseDir = cacheRootOverride ?? p.join(Directory.systemTemp.path, 'dc_cbz_cache');
    final outDir = Directory(p.join(baseDir, hash));
    await outDir.create(recursive: true);

    final imagePaths = <String>[];
    var totalExtracted = 0;
    for (var i = 0; i < imgEntries.length; i++) {
      final data = imgEntries[i].content as List<int>;
      totalExtracted += data.length;
      if (totalExtracted > _maxComicEntryBytes) break;
      final ext = p.extension(imgEntries[i].name).toLowerCase();
      final outPath = p.join(outDir.path, '${i.toString().padLeft(4, '0')}$ext');
      final outFile = File(outPath);
      if (!await outFile.exists()) {
        await outFile.writeAsBytes(data, flush: false);
      }
      imagePaths.add(outPath);
    }
    if (imagePaths.isEmpty) return null;
    return LocalComicPayload(comicTitle: p.basenameWithoutExtension(filePath), imagePaths: imagePaths);
  }

  static String? _extractHtmlTitle(String html) {
    final m = RegExp(r'<(?:h1|h2|title)[^>]*>(.*?)</(?:h1|h2|title)>', caseSensitive: false, dotAll: true).firstMatch(html);
    final raw = m?.group(1)?.replaceAll(RegExp(r'<[^>]+>'), '').trim() ?? '';
    return raw.isEmpty ? null : raw;
  }

  static String _stripHtml(String html) {
    return html
        .replaceAll(RegExp(r'<(?:script|style)[^>]*>.*?</(?:script|style)>', caseSensitive: false, dotAll: true), '')
        .replaceAll(RegExp(r'<(?:/p|/div|br\s*/?|/h[1-6]|/li)[^>]*>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&amp;', '&')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
  }

  static int _naturalCompare(String a, String b) {
    final tokenRe = RegExp(r'(\d+|\D+)');
    final ta = tokenRe.allMatches(a.toLowerCase()).map((m) => m.group(0)!).toList();
    final tb = tokenRe.allMatches(b.toLowerCase()).map((m) => m.group(0)!).toList();
    final len = math.min(ta.length, tb.length);
    for (var i = 0; i < len; i++) {
      final na = int.tryParse(ta[i]);
      final nb = int.tryParse(tb[i]);
      final cmp = (na != null && nb != null) ? na.compareTo(nb) : ta[i].compareTo(tb[i]);
      if (cmp != 0) return cmp;
    }
    return ta.length.compareTo(tb.length);
  }
}
