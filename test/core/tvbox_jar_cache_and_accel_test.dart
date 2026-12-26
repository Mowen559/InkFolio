import 'dart:io';
import 'package:archive/archive.dart';
import 'package:deepcloud_mobile/core/toolkits/pc_jar_cache_helper.dart';
import 'package:deepcloud_mobile/core/toolkits/pc_tvbox_credential_sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  tearDown(() {
    PcJarCacheHelper.invalidateAll();
    PcTvboxCredentialSync.invalidateCache();
  });

  test('PcJarCacheHelper inspects jar via Isolate, detects native shell, and caches by stamp', () async {
    final tmp = await Directory.systemTemp.createTemp('dc_jar_meta_');
    try {
      final arch = Archive()
        ..addFile(ArchiveFile('com/example/Plain.class', 3, [1, 2, 3]))
        ..addFile(ArchiveFile('assets/demo.guard', 1, [9]));
      final jarFile = File(p.join(tmp.path, 'spider.jar'));
      await jarFile.writeAsBytes(ZipEncoder().encode(arch)!, flush: true);

      final m1 = await PcJarCacheHelper.inspectJar(jarFile);
      final m2 = await PcJarCacheHelper.inspectJar(jarFile);
      expect(m1.hasClass, isTrue);
      expect(m1.nativeHint, 'demo.guard');
      expect(m1.classEntries.contains('com/example/Plain.class'), isTrue);
      expect(identical(m1, m2), isTrue);
    } finally {
      await tmp.delete(recursive: true);
    }
  });

  test('PcJarCacheHelper supports single-flight merge and negative cache forceRetry', () async {
    final tmp = await Directory.systemTemp.createTemp('dc_jar_sf_');
    try {
      var calls = 0;
      final out = File(p.join(tmp.path, 'a.jar'));
      final res = await Future.wait([
        PcJarCacheHelper.singleFlightDownload('k1', () async {
          calls++;
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await out.writeAsBytes([1, 2, 3]);
          return out;
        }),
        PcJarCacheHelper.singleFlightDownload('k1', () async {
          calls++;
          return out;
        }),
      ]);
      expect(calls, 1);
      expect(res[0].path, res[1].path);

      PcJarCacheHelper.putNegativeCache('bad_key', 'boom');
      expect(PcJarCacheHelper.getNegativeCache('bad_key'), 'boom');
      expect(PcJarCacheHelper.getNegativeCache('bad_key', forceRetry: true), isNull);
    } finally {
      await tmp.delete(recursive: true);
    }
  });

  test('PcJarCacheHelper builds direct Dex2jarCmd command bypassing bat shell on script dir with lib', () async {
    final tmp = await Directory.systemTemp.createTemp('dc_d2j_ 中文 ');
    try {
      final libDir = Directory(p.join(tmp.path, 'lib'))..createSync(recursive: true);
      File(p.join(libDir.path, 'dex2jar.jar')).writeAsBytesSync([1]);
      final d2jScript = File(p.join(tmp.path, Platform.isWindows ? 'd2j-dex2jar.bat' : 'd2j-dex2jar.sh'))
        ..writeAsStringSync('@echo off');

      final cmd = PcJarCacheHelper.buildDex2JarCommand(
        javaExe: 'java',
        d2jBin: d2jScript.path,
        rawJarPath: p.join(tmp.path, 'in.jar'),
        outPartPath: p.join(tmp.path, 'out.part.jar'),
        rawByteLength: 4 * 1024 * 1024,
      );
      expect(cmd.exe, 'java');
      expect(cmd.runInShell, isFalse);
      expect(cmd.args, contains('com.googlecode.dex2jar.tools.Dex2jarCmd'));
      expect(cmd.args, contains('-Xmx512m'));
    } finally {
      await tmp.delete(recursive: true);
    }
  });

  test('PcTvboxCredentialSync short-circuits unchanged credentials without rewriting state file', () async {
    final tmp = await Directory.systemTemp.createTemp('dc_cred_sc_');
    try {
      final cacheDir = Directory(p.join(tmp.path, 'cache'));
      final tempDir = Directory(p.join(tmp.path, 'tmp'));
      final r1 = await PcTvboxCredentialSync.sync(
        cacheDir: cacheDir,
        credentials: {'quark': 'ck=1'},
        tempRootOverride: tempDir,
      );
      expect(r1.changed, isTrue);
      final stateFile = File(p.join(cacheDir.path, 'managed_creds_state.json'));
      final mtime1 = await stateFile.lastModified();
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final r2 = await PcTvboxCredentialSync.sync(
        cacheDir: cacheDir,
        credentials: {'quark': 'ck=1'},
        tempRootOverride: tempDir,
      );
      expect(r2.changed, isFalse);
      expect(await stateFile.lastModified(), mtime1);
    } finally {
      await tmp.delete(recursive: true);
    }
  });
}
