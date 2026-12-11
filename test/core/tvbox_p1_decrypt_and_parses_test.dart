import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_resource_source_store.dart';
import 'package:deepcloud_mobile/core/toolkits/tvbox_config_decryptor.dart';
import 'package:deepcloud_mobile/core/toolkits/tvbox_live_parser.dart';
import 'package:deepcloud_mobile/core/toolkits/tvbox_parse_resolver.dart';

class _StubJsonParserAdapter implements HttpClientAdapter {
  final Map<String, ({int status, String body})> responsesByHost;
  final List<String> requestedUrls = [];

  _StubJsonParserAdapter(this.responsesByHost);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requestedUrls.add(options.uri.toString());
    final hit = responsesByHost[options.uri.host];
    final status = hit?.status ?? 502;
    final body = hit?.body ?? '{}';
    return ResponseBody.fromString(
      body,
      status,
      headers: {Headers.contentTypeHeader: ['application/json']},
    );
  }

  @override
  void close({bool force = false}) {}
}

String _toHex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

String _pad16Zero(String raw) => raw.padRight(16, '0').substring(0, 16);

String _encryptTvBoxHex(String jsonText, {String keySeed = 'demoKey', String ivTail = '1234567890123'}) {
  final key = enc.Key.fromUtf8(_pad16Zero(keySeed));
  final iv = enc.IV.fromUtf8(_pad16Zero(ivTail));
  final encrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc));
  final encrypted = encrypter.encryptBytes(utf8.encode(jsonText), iv: iv);
  return '2423${_toHex(utf8.encode(keySeed))}2324${_toHex(encrypted.bytes)}${_toHex(utf8.encode(ivTail))}';
}

void main() {
  late Database db;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(version: 1, onCreate: DatabaseSchemaMigrator.createDB),
    );
    await DatabaseSchemaMigrator.ensureTableColumns(db);
    AppDatabase.instance.setDatabaseForTesting(db);
  });

  tearDown(() async {
    AppDatabase.instance.setDatabaseForTesting(null);
    await db.close();
  });

  test('TvBoxConfigDecryptor decodes image-steganographic **Base64 and AES-128-CBC hex configs', () {
    final sampleJson = jsonEncode({
      'sites': [
        {'key': 'cms1', 'name': '测试CMS', 'type': 1, 'api': 'https://cms.example/api.php/provide/vod/'}
      ],
      'parses': [
        {'name': 'JSON线', 'type': 1, 'url': 'https://jx.example/api?url='}
      ],
      'flags': ['qq', 'iqiyi'],
    });

    // 1. Binary image prefix + `**` + Base64
    final pngPrefix = <int>[0x89, 0x50, 0x4E, 0x47, 0xFF, 0x00, 0x0A, 0x2A, 0x2A];
    final b64Bytes = utf8.encode(base64.encode(utf8.encode(sampleJson)));
    final combinedBytes = <int>[...pngPrefix, ...b64Bytes];
    final decodedFromImage = TvBoxConfigDecryptor.decryptToJsonText('', rawBytes: combinedBytes);
    expect(jsonDecode(decodedFromImage)['sites'], isNotEmpty);

    // 2. TVBox `$#key#$` AES-128-CBC hex cipher
    final hexCipher = _encryptTvBoxHex(sampleJson);
    final decodedFromAes = TvBoxConfigDecryptor.decryptToJsonText(hexCipher);
    expect(jsonDecode(decodedFromAes)['parses'], hasLength(1));

    // 3. Encrypted multi-repo JSON
    final multiJson = jsonEncode({
      'urls': [
        {'name': '加密主仓', 'url': 'https://repo.example/main.json'}
      ]
    });
    final multiOut = TvBoxLiveParser.parseMultiRepoEntries('HEADER**${base64.encode(utf8.encode(multiJson))}');
    expect(multiOut.single['name'], equals('加密主仓'));
  });

  test('TvBoxLiveParser extracts tvbox_parses and TvBoxParseResolver resolves parse:1 VIP URLs', () async {
    final cfgText = _encryptTvBoxHex(jsonEncode({
      'sites': [
        {'key': 's1', 'name': '示例源', 'type': 1, 'api': 'https://vod.example/api.php'}
      ],
      'parses': [
        {
          'name': '通用Web',
          'type': 0,
          'url': 'https://webjx.example/?url=',
        },
        {
          'name': '鹅厂专解',
          'type': 1,
          'url': 'https://qqjx.example/parse?v=',
          'ext': {
            'flag': ['qq']
          }
        },
      ],
      'flags': ['qq', 'youku'],
    }));

    final entries = TvBoxLiveParser.parseTvBoxConfigText(cfgText, sourceLabel: '社区测试仓');
    await DslResourceSourceStore.upsertAll(entries);

    final parsesEntry = entries.firstWhere((e) => e.kind == 'tvbox_parses');
    expect(parsesEntry.cachedChannels.length, equals(2));
    expect(jsonDecode(parsesEntry.ext)['flags'], equals(['qq', 'youku']));

    final siteEntry = entries.firstWhere((e) => e.kind == 'tvbox_cms');
    final adapter = _StubJsonParserAdapter({
      'qqjx.example': (
        status: 200,
        body: jsonEncode({
          'code': 200,
          'url': 'https://cdn.example/vip/stream.m3u8',
          'header': {'Referer': 'https://v.qq.com/'},
        }),
      ),
    });
    final dio = Dio()..httpClientAdapter = adapter;

    // 1. Direct m3u8 stream bypasses parser even if parse==1
    final directOut = await TvBoxParseResolver.finalizePlayOutput(
      {'url': 'https://cdn.example/direct.m3u8', 'parse': 1},
      entry: siteEntry,
      dio: dio,
    ) as Map;
    expect(directOut['url'], equals('https://cdn.example/direct.m3u8'));
    expect(adapter.requestedUrls, isEmpty);

    // 2. Official VIP URL with parse==1 resolves through type-1 JSON parser matching flag
    final resolvedOut = await TvBoxParseResolver.finalizePlayOutput(
      {'url': 'https://v.qq.com/x/cover/abc.html', 'parse': 1, 'flag': 'qq'},
      entry: siteEntry,
      dio: dio,
      flag: 'qq',
    ) as Map;
    expect(resolvedOut['parse'], equals(0));
    expect(resolvedOut['url'], equals('https://cdn.example/vip/stream.m3u8'));
    expect(resolvedOut['parsedBy'], equals('鹅厂专解'));
    expect(resolvedOut['header'], equals({'Referer': 'https://v.qq.com/'}));

    // 3. When JSON parsers fail, falls back cleanly to type-0 webSniffCandidates
    final failDio = Dio()..httpClientAdapter = _StubJsonParserAdapter({'qqjx.example': (status: 502, body: '{}')});
    final sniffOut = await TvBoxParseResolver.finalizePlayOutput(
      {'url': 'https://v.qq.com/x/cover/abc.html', 'parse': 1},
      entry: siteEntry,
      dio: failDio,
      flag: 'qq',
    ) as Map;
    expect(sniffOut['parse'], equals(1));
    expect(sniffOut['parseUrl'], startsWith('https://webjx.example/?url='));
    expect((sniffOut['webSniffCandidates'] as List).length, equals(1));
  });
}
