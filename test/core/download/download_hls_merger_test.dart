import 'dart:io';
import 'dart:typed_data';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:deepcloud_mobile/core/download/download_hls_merger.dart';

void main() {
  test('DownloadHlsMerger persists merge toggle (default true)', () async {
    final tmpDir = await Directory.systemTemp.createTemp('hls_pref_test_');
    DownloadHlsMerger.debugConfigDirOverride = tmpDir.path;
    addTearDown(() async {
      DownloadHlsMerger.debugConfigDirOverride = null;
      await tmpDir.delete(recursive: true);
    });

    expect(await DownloadHlsMerger.isMergeEnabled(), isTrue);
    await DownloadHlsMerger.setMergeEnabled(false);
    expect(await DownloadHlsMerger.isMergeEnabled(), isFalse);
    await DownloadHlsMerger.setMergeEnabled(true);
    expect(await DownloadHlsMerger.isMergeEnabled(), isTrue);
  });

  test('DownloadHlsMerger decrypts AES-128-CBC segments and merges into single file', () async {
    final tmpDir = await Directory.systemTemp.createTemp('hls_merge_test_');
    addTearDown(() => tmpDir.delete(recursive: true));

    final keyBytes = Uint8List.fromList(List.generate(16, (i) => i + 1));
    final ivBytes = Uint8List.fromList(List.generate(16, (i) => 16 - i));
    final encrypter = enc.Encrypter(enc.AES(enc.Key(keyBytes), mode: enc.AESMode.cbc));

    final plain0 = Uint8List.fromList([0x47, 0x40, 0x00, 0x10, 1, 2, 3, 4]);
    final plain1 = Uint8List.fromList([0x47, 0x40, 0x01, 0x11, 5, 6, 7, 8]);
    final cipher0 = encrypter.encryptBytes(plain0, iv: enc.IV(ivBytes)).bytes;
    final cipher1 = encrypter.encryptBytes(plain1, iv: enc.IV(ivBytes)).bytes;

    final keyFile = File(p.join(tmpDir.path, 'enc.key'))..writeAsBytesSync(keyBytes);
    final seg0 = File(p.join(tmpDir.path, 'segment_00000.ts'))..writeAsBytesSync(cipher0);
    final seg1 = File(p.join(tmpDir.path, 'segment_00001.ts'))..writeAsBytesSync(cipher1);
    final m3u8 = File(p.join(tmpDir.path, 'index.m3u8'))
      ..writeAsStringSync('#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="enc.key"\nsegment_00000.ts\nsegment_00001.ts\n');

    final merged = await DownloadHlsMerger.mergeToSingleVideo(
      taskDir: tmpDir,
      segmentFiles: [seg0, seg1],
      localM3u8Path: m3u8.path,
      encKeyPath: keyFile.path,
      keyIv: ivBytes,
    );

    expect(merged, isNotNull);
    final outFile = File(merged!.path);
    expect(outFile.existsSync(), isTrue);
    expect(outFile.readAsBytesSync(), equals([...plain0, ...plain1]));
    expect(seg0.existsSync(), isFalse);
    expect(seg1.existsSync(), isFalse);
    expect(m3u8.existsSync(), isFalse);
  });
}
