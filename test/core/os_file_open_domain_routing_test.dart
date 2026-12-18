import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:deepcloud_mobile/core/market/os_file_open_coordinator.dart';
import 'package:deepcloud_mobile/core/market/os_local_reader_open_helper.dart';
import 'package:deepcloud_mobile/core/player/audio_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('OS File Open Domain Dispatch (P3-C)', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('dc_os_open_');
      OsFileOpenCoordinator.instance.playAudioOverride = null;
      OsFileOpenCoordinator.instance.pushNamedOverride = null;
      OsFileOpenCoordinator.instance.applyLyricOverride = null;
    });

    tearDown(() async {
      OsFileOpenCoordinator.instance.playAudioOverride = null;
      OsFileOpenCoordinator.instance.pushNamedOverride = null;
      OsFileOpenCoordinator.instance.applyLyricOverride = null;
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('4.1 识别合法 EPUB / CBZ / TXT 小说样本（并区分直播清单 TXT）', () async {
      final epubPath = p.join(tempDir.path, 'sample.epub');
      final epubArch = Archive()
        ..addFile(ArchiveFile.string(
          'META-INF/container.xml',
          '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
          '<rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>',
        ))
        ..addFile(ArchiveFile.string(
          'OEBPS/content.opf',
          '<package xmlns="http://www.idpf.org/2007/opf" xmlns:dc="http://purl.org/dc/elements/1.1/">'
          '<metadata><dc:title>星海微光</dc:title></metadata>'
          '<manifest><item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/></manifest>'
          '<spine><itemref idref="c1"/></spine></package>',
        ))
        ..addFile(ArchiveFile.string(
          'OEBPS/ch1.xhtml',
          '<html><head><title>第一章 起航</title></head><body><p>飞船离开近地轨道。</p></body></html>',
        ));
      await File(epubPath).writeAsBytes(ZipEncoder().encode(epubArch)!);

      final epub = await OsLocalReaderOpenHelper.parseEpubFile(epubPath);
      expect(epub, isNotNull);
      expect(epub!.bookTitle, '星海微光');
      expect(epub.chapters.length, 1);
      expect(epub.chapters.first['title'], '第一章 起航');
      expect(epub.chapters.first['content'], contains('飞船离开近地轨道'));

      final cbzPath = p.join(tempDir.path, 'manga.cbz');
      final cbzArch = Archive()
        ..addFile(ArchiveFile('10.png', 3, [1, 2, 3]))
        ..addFile(ArchiveFile('2.png', 3, [4, 5, 6]));
      await File(cbzPath).writeAsBytes(ZipEncoder().encode(cbzArch)!);

      final cbz = await OsLocalReaderOpenHelper.extractCbzFile(
        cbzPath,
        cacheRootOverride: p.join(tempDir.path, 'cbz_cache'),
      );
      expect(cbz, isNotNull);
      expect(cbz!.imagePaths.length, 2);
      expect(cbz.imagePaths[0], endsWith('0000.png'));
      expect(File(cbz.imagePaths[0]).readAsBytesSync(), [4, 5, 6]); // 自然序 2.png 排在 10.png 前

      expect(OsLocalReaderOpenHelper.looksLikeTxtNovel('#EXTM3U\n#EXTINF:-1,CCTV1\nhttp://a.ts'), isFalse);
      expect(OsLocalReaderOpenHelper.looksLikeTxtNovel('第一章 引子\n天朗气清，惠风和畅。'), isTrue);
    });

    testWidgets('4.2 按后缀分域精确分发音频 / 视频 / 小说 / 漫画 / LRC', (tester) async {
      final dispatchedRoutes = <({String route, Object? args})>[];
      AudioTrack? playedTrack;
      String? appliedLrc;

      OsFileOpenCoordinator.instance.playAudioOverride = (t) async => playedTrack = t;
      OsFileOpenCoordinator.instance.pushNamedOverride = (r, a) async => dispatchedRoutes.add((route: r, args: a));
      OsFileOpenCoordinator.instance.applyLyricOverride = (lrc, {sourceLabel}) => appliedLrc = lrc;

      final mp3 = File(p.join(tempDir.path, '夜曲.mp3'))..writeAsBytesSync([0]);
      final mp4 = File(p.join(tempDir.path, '短片.mp4'))..writeAsBytesSync([0]);
      final txt = File(p.join(tempDir.path, '雪中.txt'))
        ..writeAsStringSync('第一章 风雪夜\n大雪纷飞，剑气如虹。\n第二章 入城\n城门缓缓开启。', encoding: utf8);
      final lrc = File(p.join(tempDir.path, '夜曲.lrc'))..writeAsStringSync('[00:01.00]一群嗜血的蚂蚁');

      late BuildContext hostCtx;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(builder: (ctx) {
            hostCtx = ctx;
            return const SizedBox.shrink();
          }),
        ),
      ));

      await tester.runAsync(() async {
        await OsFileOpenCoordinator.instance.dispatchFileForTesting(hostCtx, mp3.path);
        expect(playedTrack?.title, '夜曲');
        expect(dispatchedRoutes.last.route, '/audio_stage');

        await OsFileOpenCoordinator.instance.dispatchFileForTesting(hostCtx, mp4.path);
        expect(dispatchedRoutes.last.route, '/player');

        await OsFileOpenCoordinator.instance.dispatchFileForTesting(hostCtx, txt.path);
        expect(dispatchedRoutes.last.route, '/novel_reader');
        final novelArgs = dispatchedRoutes.last.args as Map<String, dynamic>;
        expect((novelArgs['chapters'] as List).length, 2);

        await OsFileOpenCoordinator.instance.dispatchFileForTesting(hostCtx, lrc.path);
        expect(appliedLrc, contains('一群嗜血的蚂蚁'));
      });
    });
  });
}
