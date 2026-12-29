import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:deepcloud_mobile/core/import/unified_import_detector.dart';
import 'package:deepcloud_mobile/core/import/unified_import_models.dart';
import 'package:deepcloud_mobile/core/import/unified_import_router.dart';
import 'package:deepcloud_mobile/core/toolkits/unified_source_domain.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('detects DSL app, TVBox JSON, .dcskin 2.0, live playlist, and ambiguous URL', () {
    final dsl = UnifiedImportDetector.inspectText('dcapp1:eyJ0ZXN0IjoxfQ==');
    expect(dsl?.kind, UnifiedImportKind.dslApp);
    expect(dsl?.confidence, ImportConfidence.high);

    final tvbox = UnifiedImportDetector.inspectText(
      jsonEncode({'spider': './x.jar', 'sites': [{'key': 'a', 'name': 'A'}]}),
    );
    expect(tvbox?.kind, UnifiedImportKind.tvboxConfig);
    expect(tvbox?.confidence, ImportConfidence.high);
    expect(tvbox?.summary, contains('1 个站点'));

    final skin = UnifiedImportDetector.inspectText(
      jsonEncode({
        'schemaVersion': '2.0.0',
        'name': '水墨丹青',
        'primary': '#3F6A85',
        'palettes': {'light': {'bg': '#F7F4EE', 'surface': '#FDFCF9', 'primary': '#3F6A85', 'textPrimary': '#1D242B'}},
      }),
    );
    expect(skin?.kind, UnifiedImportKind.skinPackage);
    expect(skin?.confidence, ImportConfidence.high);

    final live = UnifiedImportDetector.inspectText('#EXTM3U\n#EXTINF:-1,CCTV1\nhttps://example.com/1.m3u8');
    expect(live?.kind, UnifiedImportKind.livePlaylist);
    expect(live?.confidence, ImportConfidence.high);

    final unknownUrl = UnifiedImportDetector.inspectText('https://example.com/feed');
    expect(unknownUrl?.kind, UnifiedImportKind.sourceUrl);
    expect(unknownUrl?.confidence, ImportConfidence.low);
    expect(unknownUrl?.needsOverrideHint, isTrue);
    expect(unknownUrl?.allowedOverrides.contains(UnifiedImportKind.danmakuApi), isTrue);

    final danmakuUrl = UnifiedImportDetector.inspectText('https://dm.example.com/api/v2/search/anime');
    expect(danmakuUrl?.kind, UnifiedImportKind.danmakuApi);
    expect(danmakuUrl?.needsOverrideHint, isTrue);
  });

  test('detects .py, .dcbackup, and zip manifest categories read-only', () async {
    final tmp = Directory.systemTemp.createTempSync('smart_import_test_');
    addTearDown(() => tmp.deleteSync(recursive: true));

    final pyFile = File('${tmp.path}/demo.py')..writeAsStringSync('class Spider: pass');
    final pyPlan = await UnifiedImportDetector.inspectFiles([pyFile.path]);
    expect(pyPlan.kind, UnifiedImportKind.pythonSource);
    expect(pyPlan.confidence, ImportConfidence.high);
    expect(pyPlan.isDestructive, isFalse);

    final backupFile = File('${tmp.path}/my.dcbackup')..writeAsBytesSync(const [1, 2, 3]);
    final backupPlan = await UnifiedImportDetector.inspectFiles([backupFile.path]);
    expect(backupPlan.kind, UnifiedImportKind.backupArchive);
    expect(backupPlan.isDestructive, isTrue);

    final backupZip = Archive()
      ..addFile(ArchiveFile('backup_manifest.json', 2, utf8.encode('{}')));
    final zipPath = '${tmp.path}/full.zip';
    File(zipPath).writeAsBytesSync(ZipEncoder().encode(backupZip)!);
    final zipPlan = await UnifiedImportDetector.inspectFiles([zipPath]);
    expect(zipPlan.kind, UnifiedImportKind.backupArchive);
    expect(zipPlan.isDestructive, isTrue);

    final sourceZip = Archive()
      ..addFile(ArchiveFile('spiders/site.py', 4, utf8.encode('pass')));
    final srcZipPath = '${tmp.path}/pack.zip';
    File(srcZipPath).writeAsBytesSync(ZipEncoder().encode(sourceZip)!);
    final srcPlan = await UnifiedImportDetector.inspectFiles([srcZipPath]);
    expect(srcPlan.kind, UnifiedImportKind.sourcePack);
    expect(srcPlan.needsOverrideHint, isTrue);
  });

  test('detects local .js files (LX v2, MusicFree, drpy2, CatVod, generic JS) read-only', () async {
    final tmp = Directory.systemTemp.createTempSync('smart_import_js_test_');
    addTearDown(() => tmp.deleteSync(recursive: true));

    final lxFile = File('${tmp.path}/demo_lx.js')
      ..writeAsStringSync('''
        /**
         * @name 示例音源
         * @version 1.0.0
         */
        const { EVENT_NAMES, on } = globalThis.lx;
        on(EVENT_NAMES.request, async ({ source }) => source === 'kw' ? '' : '');
      ''');
    final lxPlan = await UnifiedImportDetector.inspectFiles([lxFile.path]);
    expect(lxPlan.kind, UnifiedImportKind.lxMusicSource);
    expect(lxPlan.confidence, ImportConfidence.high);
    expect(lxPlan.title, '示例音源');
    expect(lxPlan.summary, contains('kw'));

    final mfFile = File('${tmp.path}/mf_plugin.js')
      ..writeAsStringSync('''
        module.exports = {
          platform: 'DemoMF',
          version: '1.0.0',
          search: async () => ({ data: [] }),
          getMediaSource: async () => ({ url: '' }),
        };
      ''');
    final mfPlan = await UnifiedImportDetector.inspectFiles([mfFile.path]);
    expect(mfPlan.kind, UnifiedImportKind.lxMusicSource);
    expect(mfPlan.confidence, ImportConfidence.high);
    expect(mfPlan.summary, contains('MusicFree'));

    final drpyFile = File('${tmp.path}/video_site.js')
      ..writeAsStringSync('''
        var rule = {
          host: 'https://video.example',
          class_parse: '.nav li',
          推荐: '.list',
          一级: '.item',
        };
      ''');
    final drpyPlan = await UnifiedImportDetector.inspectFiles([drpyFile.path]);
    expect(drpyPlan.kind, UnifiedImportKind.tvboxConfig);
    expect(drpyPlan.confidence, ImportConfidence.high);

    final catFile = File('${tmp.path}/index.js')
      ..writeAsStringSync('function start() {} catServerFactory(start);');
    final catPlan = await UnifiedImportDetector.inspectFiles([catFile.path]);
    expect(catPlan.kind, UnifiedImportKind.catvodConfig);
    expect(catPlan.confidence, ImportConfidence.medium);
    expect(catPlan.needsOverrideHint, isTrue);

    final genericJs = File('${tmp.path}/custom.js')..writeAsStringSync('console.log(1);');
    final genericPlan = await UnifiedImportDetector.inspectFiles([genericJs.path]);
    expect(genericPlan.confidence, ImportConfidence.low);
    expect(genericPlan.needsOverrideHint, isTrue);
    expect(genericPlan.allowedOverrides, contains(UnifiedImportKind.lxMusicSource));
  });

  test('UnifiedImportRouter.buildUrlSourceEntry creates valid audio_custom_script entry for LX URL', () {
    final entry = UnifiedImportRouter.buildUrlSourceEntry(
      'https://example.com/lx-source.js',
      UnifiedImportKind.lxMusicSource,
    );
    expect(entry.kind, 'audio_custom_script');
    expect(entry.domain, UnifiedSourceDomain.audio);
    expect(entry.originType, UnifiedSourceDomain.originUserImported);
    expect(entry.roles, ['audio-resolver']);
    expect(entry.group, '音乐音源');
    expect(UnifiedSourceDomain.audioKinds, contains(entry.kind));

    final custom = UnifiedImportRouter.buildUrlSourceEntry(
      'https://example.com/lx-source.js',
      UnifiedImportKind.lxMusicSource,
      customTitle: '我的洛雪源',
      targetGroup: '主力音源',
    );
    expect(custom.title, '我的洛雪源');
    expect(custom.group, '主力音源');
  });
}
