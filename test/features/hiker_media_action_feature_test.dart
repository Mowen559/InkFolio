import 'package:deepcloud_mobile/core/engine/episode_cluster.dart';
import 'package:deepcloud_mobile/core/engine/hiker_isolate_runner.dart';
import 'package:deepcloud_mobile/core/player/hiker_media_action.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/core/router/hiker_media_router.dart';
import 'package:deepcloud_mobile/core/network/http_client.dart';
import 'package:deepcloud_mobile/core/util/hiker_url_resolver.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('Click mutations preserve order and do not launch inserted links',
      () async {
    final runner = HikerIsolateRunner(
        rule: HikerRule(
      id: 'action-mutation',
      title: 'Action mutation',
      url: 'hiker://empty',
    ));
    addTearDown(() async {
      runner.dispose();
      await runner.closed;
    });
    await runner.initSandbox(
      currentUrl: 'hiker://empty',
      initialPageParams: {'episode': 2},
    );
    const script = '''
js:
updateItem('status', {title: 'Selected ' + MY_PARAMS.episode});
addItemAfter('status', {title:'Play',url:'https://example.test/play.m3u8'});
return 'hiker://empty';
''';
    final result = await runner.executeCode(script, fromAction: true);
    expect(result, isEmpty, reason: result.map((item) => item.toJson()).join());
    expect(runner.collectedUiActions.map((action) => action.action),
        ['updateItem', 'addItemAfter']);

    final next = await runner.executeCode(
      "js:return 'https://example.test/play.m3u8';",
      fromAction: true,
    );
    expect(next.single.url, 'https://example.test/play.m3u8');
    expect(runner.collectedUiActions, isEmpty);
  });

  test('Single episode uses the resolved source without re-running lazyRule',
      () {
    final anchor =
        RuleItem(title: '第1集', url: 'hiker://empty@lazyRule=.js:input');
    const resolved =
        'https://example.test/play.m3u8;{Referer@https://example.test/page}';
    expect(
        EpisodeCluster.resolveFusedVideoUrl([anchor], anchor,
            resolvedUrl: resolved),
        resolved);
  });

  test('Media headers retain cookie attributes, exact referrer and user agent',
      () {
    final parsed = HikerActionParser.extractUrlAndHeaders(
      'music://https://example.test/channel?x=1'
      '@Referer=https://example.test/watch?a=1&b=2@Cookie=s=abc; account=2@User-Agent=Native-UA',
      initialHeaders: {'referer': 'https://old.test'},
    );
    expect(parsed.url, 'https://example.test/channel?x=1');
    expect(parsed.headers, {
      'Referer': 'https://example.test/watch?a=1&b=2',
      'Cookie': 's=abc; account=2',
      'User-Agent': 'Native-UA',
    });
  });

  test('URL normalization preserves nested URLs and request header values', () {
    const referer = 'https://site.test/post/42';
    const raw = 'https://parser.test/list//fypage?url=https://site.test/watch'
        ';get;UTF-8;{Referer@$referer&&user-agent@Test-UA}';
    final url = HikerUrlResolver.resolveHikerUrl(raw, page: 2);
    final parsed = AppHttpClient.parseHikerUrl(url);
    expect(
        parsed.url, 'https://parser.test/list/2?url=https://site.test/watch');
    expect(parsed.method, 'GET');
    expect(parsed.headers['Referer'], referer);
    expect(parsed.headers['user-agent'], 'Test-UA');
  });

  test('Gallery separators stay outside an image header suffix', () {
    final nav = HikerActionParser.parseNavigation(
      'pics://https://img.test/one.png;{Referer@https://app.test&&Cookie@session=one}'
      '&&https://img.test/two.png',
    );
    expect(nav.picUrls, [
      'https://img.test/one.png;{Referer@https://app.test&&Cookie@session=one}',
      'https://img.test/two.png',
    ]);
  });

  test('Direct and rule payload audio use the same navigation kind', () {
    const url = 'https://media.test/chapter.opus?signature=1';
    expect(HikerActionParser.parseNavigation(url).kind, HikerNavKind.audio);
    expect(
      HikerActionParser.parseNavigation('{"urls":["$url"]}').kind,
      HikerNavKind.audio,
    );
    expect(
      HikerActionParser.parseNavigation(
        '{"url":"https://media.test/stream#isMusic=true#"}',
      ).kind,
      HikerNavKind.audio,
    );
    expect(
      HikerActionParser.parseNavigation('video://$url').kind,
      HikerNavKind.video,
    );
  });

  test('Detected direct and sniffed streams share rule-aware media routing',
      () {
    final audioRule = HikerRule(
      id: 'audio-detected',
      title: '有声书',
      url: 'https://book.test/detail',
    );
    expect(
      HikerMediaRouter.classifyDetected('https://media.test/chapter.mp3').kind,
      HikerNavKind.audio,
    );
    expect(
      HikerMediaRouter.classifyDetected(
        'https://media.test/chapter.m3u8',
        rule: audioRule,
      ).kind,
      HikerNavKind.audio,
      reason: 'HLS sniffed from an audiobook keeps audio routing',
    );
    expect(
      HikerMediaRouter.classifyDetected('https://media.test/movie.m3u8').kind,
      HikerNavKind.video,
    );
  });

  test('Native crypto-java asset exposes the DES interfaces used by audiobooks',
      () async {
    final runner = HikerIsolateRunner(
        rule: HikerRule(
      id: 'crypto-asset',
      title: 'Crypto asset',
      url: 'hiker://empty',
    ));
    addTearDown(() async {
      runner.dispose();
      await runner.closed;
    });
    await runner.initSandbox(currentUrl: 'hiker://empty');
    final result = await runner.executeCode(r'''
js:
var nativeCrypto = $.require('hiker://assets/crypto-java.js');
var key = nativeCrypto.Data.parseHex('133457799bbcdff1');
var cipher = nativeCrypto.Data.parseBase64('hegTVA8KtAU=');
var plain = nativeCrypto.DES.decrypt(cipher, key, {mode:'DES/ECB/NoPadding'});
setResult([{title: plain.toHex()}]);
''');
    expect(result.single.title.toLowerCase(), '0123456789abcdef');
  });

  test('resolveHikerAudioSource allows explicit #isMusic=true# redirect endpoints while blocking untagged .php pages', () async {
    final allowed = await resolveHikerAudioSource(
      'https://api.example.com/api.php?kw=429955408#isMusic=true#',
      ruleTitle: '听书',
    );
    expect(allowed, isNotNull);
    expect(allowed!.url, 'https://api.example.com/api.php?kw=429955408');

    final blocked = await resolveHikerAudioSource(
      'https://site.example.com/index.php?id=1',
      ruleTitle: '通用',
    );
    expect(blocked, isNull);
  });
}
