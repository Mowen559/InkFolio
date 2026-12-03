import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pointycastle/export.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/market/rule_import_service.dart';
import 'package:deepcloud_mobile/core/player/episode_preloader_service.dart';
import 'package:deepcloud_mobile/core/player/hiker_cenc_proxy_handler.dart';
import 'package:deepcloud_mobile/core/player/mp4_cenc_decryptor.dart';
import 'package:deepcloud_mobile/core/player/player_eof_and_progress_guard.dart';
import 'package:deepcloud_mobile/core/player/player_playback_clock.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

Uint8List _box(String type, List<int> payload) {
  final total = 8 + payload.length;
  final out = Uint8List(total);
  out[0] = (total >> 24) & 0xFF;
  out[1] = (total >> 16) & 0xFF;
  out[2] = (total >> 8) & 0xFF;
  out[3] = total & 0xFF;
  for (var i = 0; i < 4; i++) {
    out[4 + i] = type.codeUnitAt(i);
  }
  out.setRange(8, total, payload);
  return out;
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('规则覆盖更新与 MP4 CENC 解密代理', () {
    late Directory tempDir;
    late Database testDb;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('topbar_cenc_');
      testDb = await databaseFactoryFfi.openDatabase(
        p.join(tempDir.path, 'test.db'),
        options: OpenDatabaseOptions(
          version: 9,
          singleInstance: false,
          onCreate: DatabaseSchemaMigrator.createDB,
          onOpen: DatabaseSchemaMigrator.onOpen,
        ),
      );
      AppDatabase.instance.setDatabaseForTesting(testDb);
    });

    tearDown(() async {
      AppDatabase.instance.setDatabaseForTesting(null);
      await testDb.close();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('同名规则再次导入时确定性覆盖且不留重复旧行', () async {
      await AppDatabase.instance.insertOrUpdateRule(
        HikerRule(id: 'old_id_1', title: '红果测试', version: '1', url: 'hiker://old', colType: 'movie_3'),
      );
      await AppDatabase.instance.insertOrUpdateRule(
        HikerRule(id: 'old_id_2', title: '红果测试', version: '2', url: 'hiker://old2', colType: 'movie_3'),
      );

      final incomingJson = jsonEncode({
        'title': '红果测试',
        'version': 20261215,
        'url': 'hiker://new',
        'col_type': 'movie_3',
        'find_rule': 'js:setResult([])',
      });
      final res = await RuleImportService.instance.parseAndImport(incomingJson);
      expect(res.success, isTrue);

      final rows = await testDb.query('hk_rules', where: 'title = ?', whereArgs: ['红果测试']);
      expect(rows.length, 1);
      expect(rows.first['version'], '20261215');
      expect(rows.first['url'], 'hiker://new');
    });

    test('Mp4CencDecryptor 正确解密 AES-128-CTR 样本并还原 encv 为 hev1', () {
      const keyHex = '00112233445566778899aabbccddeeff';
      final key = Mp4CencDecryptor.hexToBytes(keyHex);
      final iv8 = Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]);
      final iv16 = Uint8List(16)..setRange(0, 8, iv8);

      final plainSample = Uint8List.fromList(utf8.encode('hello_cenc_12345'));
      final cipherSample = Uint8List(plainSample.length);
      CTRStreamCipher(AESEngine())
        ..init(true, ParametersWithIV(KeyParameter(key), iv16))
        ..processBytes(plainSample, 0, plainSample.length, cipherSample, 0);

      // Build minimal moov -> trak -> mdia -> minf -> stbl -> stsd -> encv (78B header + sinf/frma)
      final frma = _box('frma', utf8.encode('hev1'));
      final tenc = _box('tenc', [0, 0, 0, 0, 0, 0, 1, 8, ...List.filled(16, 0)]);
      final schi = _box('schi', tenc);
      final sinf = _box('sinf', [...frma, ...schi]);
      final encv = _box('encv', [...List.filled(78, 0), ...sinf]);
      final stsd = _box('stsd', [0, 0, 0, 0, 0, 0, 0, 1, ...encv]);
      final moov = _box('moov', _box('trak', _box('mdia', _box('minf', _box('stbl', stsd)))));

      // Build minimal moof -> traf (tfhd + trun + senc) + mdat
      // tfhd: flags=0, track_id=1 (8 bytes payload)
      final tfhd = _box('tfhd', [0, 0, 0, 0, 0, 0, 0, 1]);
      // trun: flags=0x201 (data_offset + sample_size), count=1, data_offset placeholder, sample_size=16
      final senc = _box('senc', [0, 0, 0, 0, 0, 0, 0, 1, ...iv8]);
      final trunPlaceholder = _box('trun', [0, 0, 2, 1, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 16]);
      final moofSize = 8 + 8 + tfhd.length + trunPlaceholder.length + senc.length;
      final dataOffset = moofSize + 8; // mdat header = 8
      final trun = _box('trun', [
        0, 0, 2, 1,
        0, 0, 0, 1,
        (dataOffset >> 24) & 0xFF, (dataOffset >> 16) & 0xFF, (dataOffset >> 8) & 0xFF, dataOffset & 0xFF,
        0, 0, 0, 16,
      ]);
      final moof = _box('moof', _box('traf', [...tfhd, ...trun, ...senc]));
      final mdat = _box('mdat', cipherSample);

      final mp4 = Uint8List.fromList([...moov, ...moof, ...mdat]);
      final decrypted = Mp4CencDecryptor.decryptInPlace(mp4, keyHex);

      final mdatOffset = moov.length + moof.length + 8;
      expect(utf8.decode(decrypted.sublist(mdatOffset)), 'hello_cenc_12345');
      final asciiStr = String.fromCharCodes(decrypted);
      expect(asciiStr.contains('hev1'), isTrue);
      expect(asciiStr.contains('encv'), isFalse);
    });

    test('HikerCencProxyHandler.decodeUrlParam 正确解码 base64url', () {
      const url = 'https://example.com/video.mp4?a=1&b=2';
      final b64u = base64Url.encode(utf8.encode(url)).replaceAll('=', '');
      expect(HikerCencProxyHandler.decodeUrlParam(b64u), url);
    });

    test('Mp4CencDecryptor 支持非分片 MP4 (moov/stbl 含 senc+stsz+stsc+stco)', () {
      const keyHex = '00112233445566778899aabbccddeeff';
      final key = Mp4CencDecryptor.hexToBytes(keyHex);
      final iv8 = Uint8List.fromList([9, 8, 7, 6, 5, 4, 3, 2]);
      final iv16 = Uint8List(16)..setRange(0, 8, iv8);

      final plainSample = Uint8List.fromList(utf8.encode('plain_stbl_frame'));
      final cipherSample = Uint8List(plainSample.length);
      CTRStreamCipher(AESEngine())
        ..init(true, ParametersWithIV(KeyParameter(key), iv16))
        ..processBytes(plainSample, 0, plainSample.length, cipherSample, 0);

      final frma = _box('frma', utf8.encode('hev1'));
      final tenc = _box('tenc', [0, 0, 0, 0, 0, 0, 1, 8, ...List.filled(16, 0)]);
      final sinf = _box('sinf', [...frma, ..._box('schi', tenc)]);
      final encv = _box('encv', [...List.filled(78, 0), ...sinf]);
      final stsd = _box('stsd', [0, 0, 0, 0, 0, 0, 0, 1, ...encv]);
      final stsz = _box('stsz', [0, 0, 0, 0, 0, 0, 0, 16, 0, 0, 0, 1]);
      final stsc = _box('stsc', [0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1]);
      final senc = _box('senc', [0, 0, 0, 0, 0, 0, 0, 1, ...iv8]);
      final stcoPlaceholder = _box('stco', [0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0]);
      final stblPlaceholder = _box('stbl', [...stsd, ...stsz, ...stsc, ...stcoPlaceholder, ...senc]);
      final moovSize = 8 + 8 + 8 + 8 + stblPlaceholder.length;
      final mdatDataOffset = moovSize + 8;
      final stco = _box('stco', [
        0, 0, 0, 0, 0, 0, 0, 1,
        (mdatDataOffset >> 24) & 0xFF, (mdatDataOffset >> 16) & 0xFF, (mdatDataOffset >> 8) & 0xFF, mdatDataOffset & 0xFF,
      ]);
      final moov = _box('moov', _box('trak', _box('mdia', _box('minf', _box('stbl', [...stsd, ...stsz, ...stsc, ...stco, ...senc])))));
      final mdat = _box('mdat', cipherSample);

      final mp4 = Uint8List.fromList([...moov, ...mdat]);
      final decrypted = Mp4CencDecryptor.decryptInPlace(mp4, keyHex);
      expect(utf8.decode(decrypted.sublist(mdatDataOffset)), 'plain_stbl_frame');
      expect(String.fromCharCodes(decrypted).contains('hev1'), isTrue);
    });

    test('PlayerEofAndProgressGuard.isTooEarlyToAutoNext 阻止起播初期误切下一集，短剧 2s 触发预加载', () {
      expect(
        PlayerEofAndProgressGuard.isTooEarlyToAutoNext(
          position: const Duration(seconds: 1),
          duration: const Duration(seconds: 70),
        ),
        isTrue,
      );
      expect(
        PlayerEofAndProgressGuard.isTooEarlyToAutoNext(
          position: const Duration(seconds: 68),
          duration: const Duration(seconds: 70),
        ),
        isFalse,
      );
      expect(
        EpisodePreloaderService.shouldTriggerPreload(
          position: const Duration(seconds: 1),
          duration: const Duration(seconds: 72),
          currentEpIndex: 0,
          totalEpisodes: 50,
        ),
        isTrue,
      );
    });

    test('PlayerPlaybackClock 仅在最后 3 秒提示连播下一集（兼容短剧）', () {
      final clock = PlayerPlaybackClock();
      clock.updatePosition(
        const Duration(seconds: 16),
        totalDuration: const Duration(seconds: 20),
        danmakuActive: false,
        controlsVisible: true,
        canAutoNext: true,
      );
      expect(clock.autoNextRemainingSeconds.value, -1);

      clock.updatePosition(
        const Duration(seconds: 17),
        totalDuration: const Duration(seconds: 20),
        danmakuActive: false,
        controlsVisible: true,
        canAutoNext: true,
      );
      expect(clock.autoNextRemainingSeconds.value, 3);
      clock.dispose();
    });

    test('getPlaybackProgress 按集数严格隔离且已播完集数从头播放', () async {
      await AppDatabase.instance.recordHistory(
        ruleTitle: '测试规则',
        seriesTitle: '测试短剧',
        episodeTitle: '第1集',
        detailUrl: 'https://example.com/detail/1',
        videoUrl: 'http://shared.example/play',
        progress: 65,
        duration: 68,
      );
      final ep2 = await AppDatabase.instance.getPlaybackProgress(
        'http://shared.example/play',
        detailUrl: 'https://example.com/detail/1',
        episodeTitle: '第2集',
      );
      expect(ep2, isNull);

      final ep1Finished = await AppDatabase.instance.getPlaybackProgress(
        'http://shared.example/play',
        detailUrl: 'https://example.com/detail/1',
        episodeTitle: '第1集',
      );
      expect(ep1Finished, isNull);
    });
  });
}
