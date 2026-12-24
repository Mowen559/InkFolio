import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:deepcloud_mobile/core/import/unified_import_detector.dart';
import 'package:deepcloud_mobile/core/import/unified_import_models.dart';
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
}
