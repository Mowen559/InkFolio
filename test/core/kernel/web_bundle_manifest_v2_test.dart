import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:deepcloud_mobile/core/kernel/font_asset_registry.dart';
import 'package:deepcloud_mobile/core/kernel/web_bundle_manifest.dart';

void main() {
  setUp(() => FontAssetRegistry.instance.resetForTest());

  test('legacy v1 manifest stays compatible with safe defaults', () {
    final res = WebBundleManifest.parseAndValidate(jsonEncode({
      'schemaVersion': 1,
      'id': 'legacy.demo',
      'name': 'Legacy Demo',
      'version': '1.0.0',
      'entryHtml': 'index.html',
      'slots': [
        {'slot': 'toolbar.global', 'label': 'Demo'},
      ],
      'permissions': ['host.toast'],
    }));
    expect(res.errors, isEmpty);
    final m = res.manifest!;
    expect(m.kind, 'slot');
    expect(m.inheritHostTheme, isFalse);
    expect(m.hotReloadable, isTrue);
    expect(m.compactSheets, isEmpty);
    expect(m.validateCompatibility(currentPlatform: 'android', availableNamespaces: const []), isEmpty);
  });

  test('compatibility rejects mismatched hostApi, platform, and missing namespace', () {
    final parsed = WebBundleManifest.parseAndValidate(
      jsonEncode({
        'schemaVersion': 2,
        'id': 'compat.test',
        'name': 'Compat Test',
        'version': '1.0.0',
        'entryHtml': 'index.html',
        'inheritHostTheme': true,
        'hotReloadable': false,
        'compactSheets': ['toolbar.global'],
        'compatibility': {
          'hostApiMin': 3,
          'hostApiMax': 4,
          'platforms': ['ios'],
          'requiredNamespaces': ['aria2'],
        },
        'slots': [
          {'slot': 'toolbar.global', 'label': 'Test'},
        ],
      }),
      checkCompatibility: true,
      currentPlatform: 'android',
      availableNamespaces: const ['proxy'],
    );
    expect(parsed.manifest, isNull);
    expect(parsed.errors.any((e) => e.contains('hostApi')), isTrue);
    expect(parsed.errors.any((e) => e.contains('android')), isTrue);
    expect(parsed.errors.any((e) => e.contains('aria2')), isTrue);
  });

  test('font bundle allows assets/*.ttf and licenses/* without slots, and registers in FontAssetRegistry', () async {
    final tmp = await Directory.systemTemp.createTemp('mohai_font_test_');
    addTearDown(() => tmp.delete(recursive: true));

    final fontBytes = utf8.encode('FAKE_TTF_BYTES_FOR_TEST');
    final fontHash = sha256.convert(fontBytes).toString();
    final manifestJson = jsonEncode({
      'schemaVersion': 2,
      'kind': 'font',
      'id': 'font.demo',
      'name': '示例字体包',
      'version': '1.0.0',
      'fonts': [
        {'id': 'regular', 'label': '示例楷体', 'regular': 'assets/kaiti.ttf'},
      ],
      'files': {
        'assets/kaiti.ttf': fontHash,
      },
    });

    final archive = Archive()
      ..addFile(ArchiveFile('mohai-slot.json', utf8.encode(manifestJson).length, utf8.encode(manifestJson)))
      ..addFile(ArchiveFile('assets/kaiti.ttf', fontBytes.length, fontBytes))
      ..addFile(ArchiveFile('licenses/OFL.txt', 3, utf8.encode('OFL')));
    final zipFile = File(p.join(tmp.path, 'font.zip'));
    await zipFile.writeAsBytes(ZipEncoder().encode(archive)!);

    final out = await WebBundleManifest.extractZipSafely(
      zipFile: zipFile,
      bundlesRoot: Directory(p.join(tmp.path, 'installed')),
    );
    expect(out.errors, isEmpty);
    expect(out.manifest!.isFontBundle, isTrue);

    FontAssetRegistry.instance.registerFontBundle(manifest: out.manifest!, rootDir: out.rootDir!);
    expect(FontAssetRegistry.instance.registeredFonts.length, 1);
    expect(FontAssetRegistry.instance.registeredFonts.first.displayName, '示例楷体');

    FontAssetRegistry.instance.unregisterProvider('font.demo');
    expect(FontAssetRegistry.instance.registeredFonts, isEmpty);
  });

  test('font bundle rejects html/js files and tampered SHA-256 digests', () async {
    final tmp = await Directory.systemTemp.createTemp('mohai_font_bad_');
    addTearDown(() => tmp.delete(recursive: true));

    final fontBytes = utf8.encode('GOOD_FONT');
    final badManifest = jsonEncode({
      'schemaVersion': 2,
      'kind': 'font',
      'id': 'font.bad',
      'name': 'Bad Font',
      'version': '1.0.0',
      'fonts': [
        {'id': 'main', 'regular': 'assets/a.ttf'},
      ],
      'files': {
        'assets/a.ttf': sha256.convert(utf8.encode('OTHER')).toString(),
      },
    });

    final tamperedArchive = Archive()
      ..addFile(ArchiveFile('mohai-slot.json', utf8.encode(badManifest).length, utf8.encode(badManifest)))
      ..addFile(ArchiveFile('assets/a.ttf', fontBytes.length, fontBytes));
    final tamperedZip = File(p.join(tmp.path, 'tampered.zip'));
    await tamperedZip.writeAsBytes(ZipEncoder().encode(tamperedArchive)!);
    final res1 = await WebBundleManifest.extractZipSafely(
      zipFile: tamperedZip,
      bundlesRoot: Directory(p.join(tmp.path, 'out1')),
    );
    expect(res1.manifest, isNull);
    expect(res1.errors.first, contains('SHA-256'));

    final evilManifest = jsonEncode({
      'schemaVersion': 2,
      'kind': 'font',
      'id': 'font.evil',
      'name': 'Evil Font',
      'version': '1.0.0',
      'fonts': [
        {'id': 'main', 'regular': 'assets/a.ttf'},
      ],
    });
    final evilArchive = Archive()
      ..addFile(ArchiveFile('mohai-slot.json', utf8.encode(evilManifest).length, utf8.encode(evilManifest)))
      ..addFile(ArchiveFile('assets/a.ttf', fontBytes.length, fontBytes))
      ..addFile(ArchiveFile('index.html', 4, utf8.encode('evil')));
    final evilZip = File(p.join(tmp.path, 'evil.zip'));
    await evilZip.writeAsBytes(ZipEncoder().encode(evilArchive)!);
    final res2 = await WebBundleManifest.extractZipSafely(
      zipFile: evilZip,
      bundlesRoot: Directory(p.join(tmp.path, 'out2')),
    );
    expect(res2.manifest, isNull);
    expect(res2.errors.first, contains('纯字体包仅允许'));
  });

  test('slot declaration supports presentation, preferredHeight, when, actions and rejects invalid presentation', () {
    final validRaw = jsonEncode({
      'schemaVersion': 2,
      'id': 'demo.seek-back-zip',
      'name': '回到上次跳转',
      'version': '1.0.0',
      'slots': [
        {
          'slot': 'player.bottomBar.slot3',
          'label': '回跳',
          'icon': 'history',
          'presentation': 'directAction',
          'preferredWidth': 420,
          'preferredHeight': 180,
          'when': "mediaType == 'video'",
          'actions': [
            {'type': 'playerCommand', 'command': 'seekBack'},
          ],
        },
      ],
      'permissions': ['player.control'],
    });
    final ok = WebBundleManifest.parseAndValidate(validRaw);
    expect(ok.errors, isEmpty);
    final slot = ok.manifest!.slots.first;
    expect(slot.presentation, 'directAction');
    expect(slot.isPureDirectAction, isTrue);
    expect(slot.preferredWidth, 420);
    expect(slot.preferredHeight, 180);
    expect(slot.when, "mediaType == 'video'");
    expect(slot.actions.length, 1);

    final badRaw = jsonEncode({
      'schemaVersion': 2,
      'id': 'demo.bad-pres',
      'name': 'Bad',
      'version': '1.0.0',
      'slots': [
        {'slot': 'player.bottomBar.slot1', 'label': 'Bad', 'presentation': 'unknownMode'},
      ],
    });
    final bad = WebBundleManifest.parseAndValidate(badRaw);
    expect(bad.manifest, isNull);
    expect(bad.errors.join(' '), contains('unknownMode'));
  });
}
