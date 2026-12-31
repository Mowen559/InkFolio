import 'dart:convert';
import 'dart:typed_data';
import 'package:deepcloud_mobile/core/engine/audio_script_source_runner.dart';
import 'package:deepcloud_mobile/core/toolkits/toolkit_models.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeAdapter implements HttpClientAdapter {
  RequestOptions? lastOptions;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    lastOptions = options;
    return ResponseBody.fromString(
      jsonEncode({'url': 'https://cdn.example/stream.flac', 'ok': true}),
      200,
      headers: {
        'Content-Type': ['application/json'],
        'X-Custom-Header': ['lx-ok'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final dio = Dio();

  test('normalizeQuality 兼容数字、酷我格式与别名音质', () {
    expect(AudioScriptSourceRunner.normalizeQuality('128'), '128k');
    expect(AudioScriptSourceRunner.normalizeQuality('128kmp3'), '128k');
    expect(AudioScriptSourceRunner.normalizeQuality('320'), '320k');
    expect(AudioScriptSourceRunner.normalizeQuality('320kmp3'), '320k');
    expect(AudioScriptSourceRunner.normalizeQuality('2000kflac'), 'flac');
    expect(AudioScriptSourceRunner.normalizeQuality('sq'), 'flac');
    expect(AudioScriptSourceRunner.normalizeQuality('hr'), 'flac24bit');
    expect(AudioScriptSourceRunner.normalizeQuality(''), '320k');
  });

  test('inferSourceTag 智能推断 kw / kg / tx / wy 避免网易云 ID 被误标 kw', () {
    expect(AudioScriptSourceRunner.inferSourceTag({'kwRid': '110246', 'id': '110246'}), 'kw');
    expect(AudioScriptSourceRunner.inferSourceTag({'id': '66285', 'title': '葡萄成熟时'}), 'wy');
    expect(AudioScriptSourceRunner.inferSourceTag({'hash': 'ABC', 'id': 'ABC'}), 'kg');
    expect(AudioScriptSourceRunner.inferSourceTag({'songmid': '001', 'id': '001'}), 'tx');
    expect(AudioScriptSourceRunner.inferSourceTag({'sourceTag': 'mg', 'id': '600'}), 'mg');
  });

  test('probeScript 捕获 LX v2 inited 上报的平台、动作与音质', () async {
    const script = '''
      const { EVENT_NAMES, send } = globalThis.lx;
      send(EVENT_NAMES.inited, {
        openDevTools: false,
        sources: {
          kw: { name: 'kw', type: 'music', actions: ['musicUrl', 'lyric', 'pic'], qualitys: ['128k', '320k', 'flac'] },
          wy: { name: 'wy', type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k'] }
        }
      });
    ''';
    const entry = ToolkitResourceEntry(
      id: 'lx_probe_demo',
      kind: 'audio_custom_script',
      title: 'LX Probe Demo',
      scriptCode: script,
    );
    final res = await AudioScriptSourceRunner.probeScript(entry, dio);
    expect(res['ok'], isTrue);
    expect(res['platforms'], containsAll(['kw', 'wy']));
    expect('${res['note']}', contains('kw,wy'));
  });

  test('utils.buffer / crypto (md5/randomBytes/aesEncrypt) / zlib 完整可用', () async {
    const script = '''
      const { EVENT_NAMES, on, utils } = globalThis.lx;
      on(EVENT_NAMES.request, async ({ info }) => {
        const md5Hex = utils.crypto.md5('hello');
        const rnd = utils.crypto.randomBytes(8);
        const enc = utils.crypto.aesEncrypt(utils.buffer.from('secret-msg', 'utf8'), 'aes-128-ecb', utils.buffer.from('1234567890abcdef', 'utf8'));
        const zipped = await utils.zlib.deflate(utils.buffer.from('lx-compress-test', 'utf8'));
        const unzipped = await utils.zlib.inflate(zipped);
        const text = utils.buffer.bufToString(unzipped, 'utf8');
        const b64 = utils.buffer.bufToString(enc, 'base64');
        if (md5Hex === '5d41402abc4b2a76b9719d911017c592' && rnd.length === 8 && b64.length > 0 && text === 'lx-compress-test') {
          return 'https://audio.example/' + info.type + '.flac';
        }
        return '';
      });
    ''';
    const entry = ToolkitResourceEntry(
      id: 'lx_utils_demo',
      kind: 'audio_custom_script',
      title: 'LX Utils Demo',
      scriptCode: script,
    );
    final out = await AudioScriptSourceRunner.resolveAudio(
      entry,
      {'source': 'kw', 'id': '123', 'title': '歌', 'artist': '人', 'quality': 'sq'},
      dio,
    );
    expect(out, isNotNull);
    expect(out!['url'], 'https://audio.example/flac.flac');
    expect(out['quality'], 'flac');
  });

  test('resolveAction 支持 lyric 与 pic 标准动作', () async {
    const script = '''
      const { EVENT_NAMES, on } = globalThis.lx;
      on(EVENT_NAMES.request, async ({ action, info }) => {
        if (action === 'lyric') {
          return { lyric: '[00:00.00]' + info.musicInfo.name, tlyric: '[00:00.00]翻译' };
        }
        if (action === 'pic') {
          return 'https://cover.example/' + info.musicInfo.songmid + '.jpg';
        }
        return 'https://audio.example/' + info.musicInfo.songmid + '.mp3';
      });
    ''';
    const entry = ToolkitResourceEntry(
      id: 'lx_actions_demo',
      kind: 'audio_custom_script',
      title: 'LX Actions Demo',
      scriptCode: script,
    );

    final lyric = await AudioScriptSourceRunner.resolveAction(entry, 'lyric', {'id': '99', 'title': '晴天'}, dio);
    expect(lyric?['lyric'], '[00:00.00]晴天');
    expect(lyric?['tlyric'], '[00:00.00]翻译');

    final pic = await AudioScriptSourceRunner.resolveAction(entry, 'pic', {'id': '99', 'title': '晴天'}, dio);
    expect(pic?['url'], 'https://cover.example/99.jpg');
  });

  test('完整 LX v2 扩展：Buffer / setTimeout / btoa / rsaEncrypt / request(json & 2参数)', () async {
    final mockDio = Dio();
    final fake = _FakeAdapter();
    mockDio.httpClientAdapter = fake;

    const testPubPem = '-----BEGIN PUBLIC KEY-----\n'
        'MFwwDQYJKoZIhvcNAQEBBQADSwAwSAJBALRiMLAHudeSA/x3hB2f+2NRkJso0P8b\n'
        'q2J7n7O1m3K9lD4nO4aA3pQ5T6r0d8yG4J4S0B4E6vR9S2sC6t8Z7Q0CAwEAAQ==\n'
        '-----END PUBLIC KEY-----';

    final script = '''
      const { EVENT_NAMES, on, request, utils, currentScriptInfo } = globalThis.lx;
      on(EVENT_NAMES.request, async ({ info }) => {
        const buf = Buffer.concat([Buffer.from('lx-'), Buffer.from('v2')]);
        const b64Check = atob(btoa('hello')) === 'hello';
        const hasRawScript = typeof currentScriptInfo.rawScript === 'string' && currentScriptInfo.rawScript.length > 0;
        const rsaOut = utils.crypto.rsaEncrypt(Buffer.from('abc'), ${jsonEncode(testPubPem)});
        const timerOk = await new Promise((resolve) => setTimeout(() => resolve(true), 0));
        if (!b64Check || !hasRawScript || !timerOk || utils.buffer.bufToString(buf, 'utf8') !== 'lx-v2' || rsaOut.length === 0) {
          return '';
        }
        return await new Promise((resolve, reject) => {
          request('https://mock.example/resolve', {
            method: 'POST',
            json: { id: info.musicInfo.songmid, q: info.type },
            responseType: 'buffer'
          }, (err, resp, body) => {
            if (err) return reject(err);
            if (resp.headers['x-custom-header'] !== 'lx-ok' || !(resp.bytes instanceof Uint8Array) || resp.bytes.length === 0) {
              return resolve('');
            }
            resolve(body.url);
          });
        });
      });
    ''';

    final entry = ToolkitResourceEntry(
      id: 'lx_full_v2_demo',
      kind: 'audio_custom_script',
      title: 'LX Full v2 Demo',
      scriptCode: script,
    );

    final out = await AudioScriptSourceRunner.resolveAudio(
      entry,
      {'id': '66285', 'title': '葡萄成熟时', 'quality': '2000kflac'},
      mockDio,
    );
    expect(out, isNotNull);
    expect(out!['url'], 'https://cdn.example/stream.flac');
    expect(out['quality'], 'flac');
    expect(fake.lastOptions?.method, 'POST');
    expect(fake.lastOptions?.data, jsonEncode({'id': '66285', 'q': 'flac'}));
  });

  test('buildQualityChain 与 resolveAudio 支持自动音质降级（flac24bit → flac → 320k → 128k）', () async {
    expect(AudioScriptSourceRunner.buildQualityChain('auto'), ['flac24bit', 'flac', '320k', '128k']);
    expect(AudioScriptSourceRunner.buildQualityChain('2000kflac'), ['flac', '320k', '128k']);
    expect(
      AudioScriptSourceRunner.buildQualityChain('auto', supportedQualities: ['128k', '320k']),
      ['320k', '128k'],
    );

    const script = '''
      const { EVENT_NAMES, on } = globalThis.lx;
      on(EVENT_NAMES.request, async ({ info }) => {
        if (info.type === '320k') return 'https://audio.example/fallback-320k.mp3';
        return '';
      });
    ''';
    const entry = ToolkitResourceEntry(
      id: 'lx_fallback_demo',
      kind: 'audio_custom_script',
      title: 'LX Quality Fallback Demo',
      scriptCode: script,
    );
    final out = await AudioScriptSourceRunner.resolveAudio(
      entry,
      {'id': '66285', 'quality': 'flac'},
      Dio(),
    );
    expect(out, isNotNull);
    expect(out!['url'], 'https://audio.example/fallback-320k.mp3');
    expect(out['quality'], '320k');

    // 二次调用命中直链短效缓存（无需重新执行脚本）
    final cached = await AudioScriptSourceRunner.resolveAudio(
      entry,
      {'id': '66285', 'quality': 'flac'},
      Dio(),
    );
    expect(cached?['url'], 'https://audio.example/fallback-320k.mp3');
    expect(AudioScriptSourceRunner.lastResolvedSummary, contains('缓存'));
  });

  test('单运行时复用并按 inited.sources[sourceTag] 精确裁剪音质，且支持多平台备用 ID 回退', () async {
    AudioScriptSourceRunner.clearUrlCache();
    const script = '''
      const { EVENT_NAMES, on, send } = globalThis.lx;
      globalThis.__initCount = (globalThis.__initCount || 0) + 1;
      globalThis.__tried = [];
      send(EVENT_NAMES.inited, {
        sources: {
          wy: { name: 'wy', type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k'] },
          kw: { name: 'kw', type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k', 'flac'] }
        }
      });
      on(EVENT_NAMES.request, async ({ source, info }) => {
        globalThis.__tried.push(source + ':' + info.type);
        if (source === 'kw' && info.type === 'flac') {
          return 'https://audio.example/kw-' + info.musicInfo.rid + '.flac';
        }
        return '';
      });
    ''';
    const entry = ToolkitResourceEntry(
      id: 'lx_single_rt_demo',
      kind: 'audio_custom_script',
      title: 'LX Single RT Demo',
      scriptCode: script,
    );
    final out = await AudioScriptSourceRunner.resolveAudio(
      entry,
      {'sourceTag': 'wy', 'id': '66285', 'kwRid': '228908', 'quality': 'auto'},
      Dio(),
    );
    expect(out, isNotNull);
    expect(out!['url'], 'https://audio.example/kw-228908.flac');
    expect(out['quality'], 'flac');
    expect(AudioScriptSourceRunner.lastFailureKind, AudioScriptFailureKind.none);
  });

  test('泵站超过 8 个微任务拍数不误报超时，且二进制 md5 / bodyB64 正确透传', () async {
    AudioScriptSourceRunner.clearUrlCache();
    final mockDio = Dio();
    final fake = _FakeAdapter();
    mockDio.httpClientAdapter = fake;

    const script = '''
      const { EVENT_NAMES, on, request, utils } = globalThis.lx;
      on(EVENT_NAMES.request, async () => {
        for (let i = 0; i < 12; i++) {
          await Promise.resolve();
        }
        const binMd5 = utils.crypto.md5(Buffer.from('hello', 'utf8'));
        if (binMd5 !== '5d41402abc4b2a76b9719d911017c592') return '';
        return await new Promise((resolve, reject) => {
          request('https://mock.example/bin', {
            method: 'POST',
            headers: { 'content-type': 'application/octet-stream' },
            body: new Uint8Array([1, 2, 3, 4]),
          }, (err, resp, body) => {
            if (err) return reject(err);
            resolve(body.url);
          });
        });
      });
    ''';
    const entry = ToolkitResourceEntry(
      id: 'lx_microtask_bin_demo',
      kind: 'audio_custom_script',
      title: 'LX Microtask Binary Demo',
      scriptCode: script,
    );
    final out = await AudioScriptSourceRunner.resolveAudio(
      entry,
      {'sourceTag': 'wy', 'id': '12345', 'quality': '320k'},
      mockDio,
    );
    expect(out, isNotNull);
    expect(out!['url'], 'https://cdn.example/stream.flac');
    expect(fake.lastOptions?.data, [1, 2, 3, 4]);
    expect(fake.lastOptions?.headers.keys.where((k) => k.toLowerCase() == 'content-type').length, 1);
  });

  test('不支持平台返回 unsupportedPlatform，空结果返回 trackMiss', () async {
    AudioScriptSourceRunner.clearUrlCache();
    const script = '''
      const { EVENT_NAMES, on, send } = globalThis.lx;
      send(EVENT_NAMES.inited, {
        sources: {
          kw: { name: 'kw', type: 'music', actions: ['musicUrl'], qualitys: ['320k'] }
        }
      });
      on(EVENT_NAMES.request, async () => '');
    ''';
    const entry = ToolkitResourceEntry(
      id: 'lx_miss_demo',
      kind: 'audio_custom_script',
      title: 'LX Miss Demo',
      scriptCode: script,
    );
    final unsupported = await AudioScriptSourceRunner.resolveAudio(
      entry,
      {'sourceTag': 'tx', 'songmid': '001', 'quality': '320k'},
      Dio(),
    );
    expect(unsupported, isNull);
    expect(AudioScriptSourceRunner.lastFailureKind, AudioScriptFailureKind.unsupportedPlatform);

    final miss = await AudioScriptSourceRunner.resolveAudio(
      entry,
      {'sourceTag': 'kw', 'kwRid': '999', 'quality': '320k'},
      Dio(),
    );
    expect(miss, isNull);
    expect(AudioScriptSourceRunner.lastFailureKind, AudioScriptFailureKind.trackMiss);
  });
}
