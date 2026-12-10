import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:fast_gbk/fast_gbk.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:deepcloud_mobile/core/engine/hiker_isolate_runner.dart';
import 'package:deepcloud_mobile/core/engine/js_engine/js_engine_subpages.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_models.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/player/danmaku/bilibili_danmaku_client.dart';
import 'package:deepcloud_mobile/core/player/danmaku/danmaku_match_cache.dart';
import 'package:deepcloud_mobile/core/player/danmaku/danmaku_matcher_utils.dart';
import 'package:deepcloud_mobile/core/player/danmaku/hiker_danmaku_plugin_resolver.dart';
import 'package:deepcloud_mobile/core/player/danmaku_plugin_provider.dart';
import 'package:deepcloud_mobile/core/player/danmaku_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/core/player/lyrics/lyric_match_engine.dart';
import 'package:deepcloud_mobile/core/player/lyrics/lyric_matcher_cleaner.dart';
import 'package:deepcloud_mobile/core/player/lyrics/lyric_matcher_models.dart';
import 'package:deepcloud_mobile/core/player/lyrics/lyric_online_providers.dart';
import 'package:deepcloud_mobile/core/player/models/lrc_parser.dart';
import 'package:deepcloud_mobile/core/player/models/lyric_line.dart';
import 'package:deepcloud_mobile/presentation/components/audio/lyric_stream_view.dart';

void main() {
  group('Danmaku auto-recognition pipeline', () {
    test('Weeblify mirror URL strips /api prefix and encodes /v2 path with episode param', () {
      final url1 = DanmakuService.instance.buildRequestUrl(
        isWeeblify: true,
        apiPath: '/search/episodes',
        query: {'anime': '斗破苍穹', 'episode': '212'},
      );
      final url2 = DanmakuService.instance.buildRequestUrl(
        isWeeblify: true,
        apiPath: '/api/v2/search/episodes',
        query: {'anime': '斗破苍穹'},
      );

      expect(url1, startsWith('https://api.danmaku.weeblify.app/ddp/v1?path='));
      final decoded1 = Uri.decodeComponent(Uri.parse(url1).queryParameters['path']!);
      final decoded2 = Uri.decodeComponent(Uri.parse(url2).queryParameters['path']!);
      expect(decoded1, startsWith('/v2/search/episodes?'));
      expect(decoded1, contains('episode=212'));
      expect(decoded1.contains('/api/v2'), isFalse);
      expect(decoded2, startsWith('/v2/search/episodes?'));
    });

    test('DanmakuMatcherUtils cleans titles, rejects generic words, and builds multi-candidate variants', () {
      expect(DanmakuMatcherUtils.cleanSearchTitle('【斗破苍穹】211 4K.mp4'), '斗破苍穹');
      expect(DanmakuMatcherUtils.extractEpisodeNumber('【斗破苍穹】211 4K.mp4'), 211);
      expect(DanmakuMatcherUtils.extractEpisodeNumber('第 07 话'), 7);
      expect(DanmakuMatcherUtils.extractEpisodeNumber('EP12'), 12);

      expect(DanmakuMatcherUtils.isInvalidCandidate('4K蓝光'), isTrue);
      expect(DanmakuMatcherUtils.isInvalidCandidate('第1集'), isTrue);
      expect(DanmakuMatcherUtils.isInvalidCandidate('线路1'), isTrue);
      expect(DanmakuMatcherUtils.isInvalidCandidate('201-213'), isTrue);
      expect(DanmakuMatcherUtils.isInvalidCandidate('凡人修仙传'), isFalse);

      final candidates = DanmakuMatcherUtils.buildSearchCandidates('斗破苍穹年番');
      expect(candidates, containsAllInOrder(['斗破苍穹年番', '斗破苍穹 年番', '斗破苍穹']));
    });

    test('parseXmlDanmaku unescapes XML entities and preserves time/mode/color', () {
      const xml = '<i><d p="12.5,1,25,16711680,1700000000,0,abc,1">Tom &amp; Jerry &lt;3&gt;</d></i>';
      final items = DanmakuItem.parseXmlDanmaku(xml);
      expect(items.length, 1);
      expect(items.first.time, 12.5);
      expect(items.first.mode, 1);
      expect(items.first.color, const Color(0xFFFF0000));
      expect(items.first.text, 'Tom & Jerry <3>');
    });

    test('BilibiliDanmakuClient builds WBI signature and decodes deflate & gzip XML bytes', () {
      const orig = '7cd084941338484aae1ad9425b84077c4932caff0ff746eab6f01bf08b70ac45';
      final mixinKey = BilibiliDanmakuClient.buildMixinKey(orig);
      expect(mixinKey.length, 32);

      final signed = BilibiliDanmakuClient.signWbiQuery(
        {'keyword': '凡人修仙传', 'search_type': 'video'},
        mixinKey,
        wtsOverride: 1700000000,
      );
      expect(signed, contains('wts=1700000000'));
      expect(signed, contains('&w_rid='));

      const sampleXml = '<i><d p="5.0,1,25,16777215,0,0,0,1">高能预警</d></i>';
      final rawDeflated = ZLibEncoder(raw: true).convert(utf8.encode(sampleXml));
      final gzipped = gzip.encode(utf8.encode(sampleXml));

      expect(BilibiliDanmakuClient.decodeXmlBytes(rawDeflated), contains('高能预警'));
      expect(BilibiliDanmakuClient.decodeXmlBytes(gzipped), contains('高能预警'));
    });

    test('computes local 16MB MD5 hash and auto-loads local sibling .xml danmaku', () async {
      final tempDir = await Directory.systemTemp.createTemp('dc_danmaku_test_');
      addTearDown(() => tempDir.delete(recursive: true));

      final videoPath = p.join(tempDir.path, '凡人修仙传_01.mp4');
      final xmlPath = p.join(tempDir.path, '凡人修仙传_01.xml');
      final sampleBytes = utf8.encode('fake-mp4-header-bytes-for-md5-check');
      await File(videoPath).writeAsBytes(sampleBytes);
      await File(xmlPath).writeAsString('<i><d p="8.2,1,25,16777215,0,0,0,1">本地伴生弹幕命中</d></i>');

      final hashRes = await DanmakuMatcherUtils.computeLocalFile16MbMd5(videoPath);
      expect(hashRes, isNotNull);
      expect(hashRes!.fileHash, md5.convert(sampleBytes).toString());
      expect(hashRes.fileSize, sampleBytes.length);

      final sibling = await DanmakuMatchCache.tryLoadLocalSiblingXml(videoPath);
      expect(sibling, isNotNull);
      expect(sibling!.items.length, 1);
      expect(sibling.items.first.text, '本地伴生弹幕命中');
    });
  });

  group('Lyric auto-recognition & scoring engine', () {
    test('cleanTrackMetadata splits artist/title and detects version tags', () {
      final meta = LyricMatcherScorer.cleanTrackMetadata('01. 周杰伦 - 晴天 (Live) [320K].flac');
      expect(meta.cleanArtist, '周杰伦');
      expect(meta.cleanTitle, '晴天');
      expect(meta.isLive, isTrue);
      expect(meta.isInstrumental, isFalse);
    });

    test('scoreCandidate enforces duration gating and rejects credit-only empty lyric shells', () {
      final meta = LyricMatcherScorer.cleanTrackMetadata('晴天', '周杰伦');
      const realLrc = '[00:10.00]故事的小黄花\n[00:15.00]从出生那年就飘着\n[00:20.00]童年的荡秋千\n[00:25.00]随记忆一直晃到现在';
      const creditOnlyLrc = '[00:01.00]作词：周杰伦\n[00:02.00]作曲：周杰伦\n[00:03.00]编曲：周杰伦';

      final exactCand = LyricMatcherScorer.scoreCandidate(
        meta,
        269,
        const LyricCandidate(
          id: '1',
          title: '晴天',
          artist: '周杰伦',
          durationSec: 270,
          source: 'netease',
          sourceLabel: '网易云音乐',
          lyric: realLrc,
          isSynced: true,
        ),
      );
      final mismatchCand = LyricMatcherScorer.scoreCandidate(
        meta,
        269,
        const LyricCandidate(
          id: '2',
          title: '晴天',
          artist: '周杰伦',
          durationSec: 360,
          source: 'kugou',
          sourceLabel: '酷狗高精源',
          lyric: realLrc,
          isSynced: true,
        ),
      );
      final emptyShellCand = LyricMatcherScorer.scoreCandidate(
        meta,
        269,
        const LyricCandidate(
          id: '3',
          title: '晴天',
          artist: '周杰伦',
          durationSec: 269,
          source: 'qq',
          sourceLabel: 'QQ音乐',
          lyric: creditOnlyLrc,
          isSynced: true,
        ),
      );

      expect(exactCand.score, greaterThanOrEqualTo(90));
      expect(mismatchCand.score, lessThanOrEqualTo(20));
      expect(emptyShellCand.score, 0);
    });

    test('isAudiobookTrack filters spoken chapters while allowing regular songs', () {
      expect(LyricTextSanitizer.isAudiobookTrack(title: '凡人修仙传 第015章 墨大夫'), isTrue);
      expect(LyricTextSanitizer.isAudiobookTrack(title: '夜曲', artist: '周杰伦', durationSec: 226), isFalse);
      expect(LyricTextSanitizer.isAudiobookTrack(title: '长播客', durationSec: 1800), isTrue);
    });

    test('auto-loads local sibling .lrc files in both UTF-8 and GBK encodings', () async {
      final tempDir = await Directory.systemTemp.createTemp('dc_lrc_test_');
      addTearDown(() => tempDir.delete(recursive: true));

      final mp3Utf8 = p.join(tempDir.path, '晴天.mp3');
      final lrcUtf8 = p.join(tempDir.path, '晴天.lrc');
      await File(mp3Utf8).writeAsBytes(const [1, 2, 3]);
      await File(lrcUtf8).writeAsString('[00:05.00]故事的小黄花\n[00:10.00]从出生那年就飘着\n[00:15.00]童年的荡秋千');

      final loadedUtf8 = await LyricMatchEngine.tryLoadLocalSiblingLrc(mp3Utf8);
      expect(loadedUtf8, contains('故事的小黄花'));

      final mp3Gbk = p.join(tempDir.path, '夜曲.mp3');
      final lrcGbk = p.join(tempDir.path, '夜曲.lrc');
      await File(mp3Gbk).writeAsBytes(const [1, 2, 3]);
      await File(lrcGbk).writeAsBytes(gbk.encode('[00:08.00]一群嗜血的蚂蚁\n[00:12.00]被腐肉所吸引\n[00:16.00]我面无表情'));

      final loadedGbk = await LyricMatchEngine.tryLoadLocalSiblingLrc(mp3Gbk);
      expect(loadedGbk, contains('一群嗜血的蚂蚁'));
    });

    test('LrcParser applies [offset:ms] tag and filters ad lines', () {
      const rawLrc = '''
[offset:500]
[00:01.00]关注微信公众号获取更多歌词
[00:10.00]故事的小黄花
''';
      final parsed = LrcParser.parse(rawLrc);
      expect(parsed.length, 1);
      expect(parsed.first.text, '故事的小黄花');
      expect(parsed.first.timeMs, 10500);
    });

    test('KuwoLyricProvider formats raw lrclist into standard LRC timestamps', () {
      final formatted = KuwoLyricProvider.formatKuwoLrcList([
        {'time': '12.34', 'lineLyric': '第一句歌词'},
        {'time': '01:05.50', 'lineLyric': '第二句歌词'},
      ]);
      expect(formatted, contains('[00:12.34] 第一句歌词'));
      expect(formatted, contains('[01:05.50] 第二句歌词'));
    });

    testWidgets('LyricStreamView displays source badge and triggers manual matcher callback', (tester) async {
      var opened = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LyricStreamView(
              lyrics: const [LyricLine(time: Duration(seconds: 10), text: '故事的小黄花')],
              currentIndex: 0,
              lyricSource: '网易云音乐',
              offsetMs: 500,
              onOpenLyricMatcher: () => opened = true,
            ),
          ),
        ),
      );

      expect(find.text('网易云音乐 (+0.5s)'), findsOneWidget);
      await tester.tap(find.text('网易云音乐 (+0.5s)'));
      await tester.pump();
      expect(opened, isTrue);
    });

    test('selectBestOutcome uses top non-empty candidate even below score 60 and skips empty/credit shells', () {
      const realLrc = '[00:10.00]故事的小黄花\n[00:15.00]从出生那年就飘着\n[00:20.00]童年的荡秋千\n[00:25.00]随记忆一直晃到现在';
      const creditOnly = '[00:01.00]作词：周杰伦\n[00:02.00]作曲：周杰伦\n[00:03.00]编曲：周杰伦';

      final outcome = LyricMatchEngine.selectBestOutcome(const [
        LyricCandidate(
          id: 'empty',
          title: '倒放的一生',
          artist: '陈嘉桦',
          source: 'qq',
          sourceLabel: 'QQ音乐',
          lyric: '',
          isSynced: true,
          score: 55,
        ),
        LyricCandidate(
          id: 'shell',
          title: '倒放的一生',
          artist: '陈嘉桦',
          source: 'kuwo',
          sourceLabel: '酷我高精源',
          lyric: creditOnly,
          isSynced: true,
          score: 48,
        ),
        LyricCandidate(
          id: 'low-real',
          title: '倒放的一生',
          artist: 'Ella陈嘉桦',
          source: 'netease',
          sourceLabel: '网易云音乐',
          lyric: realLrc,
          isSynced: true,
          score: 32,
        ),
      ]);

      expect(outcome.matched, isTrue);
      expect(outcome.source, 'netease');
      expect(outcome.score, 32);
      expect(outcome.lyric, contains('故事的小黄花'));

      final emptyOutcome = LyricMatchEngine.selectBestOutcome(const [
        LyricCandidate(
          id: 'only-ad',
          title: '测试',
          artist: '歌手',
          source: 'lrclib',
          sourceLabel: 'LRCLIB',
          lyric: '[00:01.00]关注微信公众号获取更多歌词',
          isSynced: true,
          score: 10,
        ),
      ]);
      expect(emptyOutcome.matched, isFalse);
      expect(emptyOutcome.lyric, isEmpty);
    });

    test('autoMatch applies first matched candidate when score < 60', () async {
      const realLrc = '[00:10.00]沉睡在无尽夜空\n[00:15.00]追寻着逆流的风\n[00:20.00]看时间倒放一生\n[00:25.00]仍记得那束光亮';
      const fakeProvider = _FakeLyricProvider([
        LyricCandidate(
          id: 'cand-1',
          title: '倒放的一生',
          artist: '陈嘉桦',
          durationSec: 215, // +27s 触发时长阻尼 (<60分)，仍应默认采用第一条
          source: 'kuwo',
          sourceLabel: '酷我高精源',
          lyric: realLrc,
          isSynced: true,
        ),
      ]);

      final outcome = await LyricMatchEngine.instance.autoMatch(
        title: '倒放的一生-《灵笼》第二季插曲',
        artist: 'Ella陈嘉桦&吴垚滔',
        durationSec: 188,
        bypassCache: true,
        providersOverride: [fakeProvider],
      );

      expect(outcome.matched, isTrue);
      expect(outcome.score, lessThan(60));
      expect(outcome.source, 'kuwo');
      expect(outcome.lyric, contains('沉睡在无尽夜空'));
    });
  });

  group('dm盒子 & local danmaku plugin resolver', () {
    test('extracts danmu#* subpages, ignores date prefixes when matching episodes, and discovers dm盒子', () {
      final dmRule = HikerRule(
        id: 'rule_dmbox',
        title: 'dm盒子',
        url: 'hiker://empty##',
        type: 'tool',
        pages: jsonEncode([
          {'path': 'dmFun', 'name': 'dmFun', 'rule': '// ok'},
          {'path': 'danmu#danmuAPI', 'name': 'API', 'rule': '// skip'},
          {'path': 'danmu#hxq_zhao', 'name': 'hxq', 'rule': '// skip'},
          {'path': 'danmu#奇Y', 'name': '奇Y', 'rule': 'search(input)'},
          {'path': 'danmu#腾X', 'name': '腾X', 'rule': 'search(input)'},
        ]),
      );
      final found = HikerDanmakuPluginResolver.findInstalledDanmakuPlugin([dmRule]);
      expect(found?.id, 'rule_dmbox');

      final reg = JsEngineSubpageRegistry()..loadFromJson(dmRule.pages);
      expect(
        HikerDanmakuPluginResolver.extractDanmuSearchSubpages(reg),
        ['danmu#腾X', 'danmu#奇Y'],
      );

      expect(HikerDanmakuPluginResolver.extractPluginEpisodeNumber('2024-08-22\t第1集_星辰之力'), 1);
      expect(HikerDanmakuPluginResolver.extractPluginEpisodeNumber('2025-11-03\t斗破苍穹_12'), 12);

      final ep1 = RuleItem(title: '2024-08-22\t1_星辰之力', url: 'hiker://empty@lazyRule=.js:ep1');
      final ep8 = RuleItem(title: '2024-08-22\t8_激战', url: 'hiker://empty@lazyRule=.js:ep8');
      expect(HikerDanmakuPluginResolver.pickBestEpisodeMatch([ep1, ep8], '第01集')?.url, ep1.url);
    });

    test('resolves danmaku via danmu#* -> show lazyRule -> episode downloadRoute & dm_share fallback', () async {
      final dmRule = HikerRule(
        id: 'rule_dmbox',
        title: 'dm盒子',
        url: 'hiker://empty##',
        type: 'tool',
        pages: jsonEncode([
          {'path': 'dmFun', 'name': 'dmFun', 'rule': '// ok'},
          {'path': 'danmu#腾X', 'name': '腾X', 'rule': 'search(input)'},
        ]),
      );
      final fakeRunner = _FakeDanmakuRunner(
        rule: dmRule,
        shows: [
          RuleItem(title: '斗破苍穹年番⭐动漫-2022', url: 'hiker://empty@lazyRule=.js:fetchShowEps'),
        ],
        episodes: [
          RuleItem(title: '2024-08-22\t第1集_星辰之力', url: 'hiker://empty@lazyRule=.js:downloadRouteEp1'),
        ],
        resolvedPath: '/D:/broken_rename_target.xml',
        dmSharePath: 'hiker://files/cache/danmu/TX_from_dp.xml',
      );

      final res = await HikerDanmakuPluginResolver.resolve(
        dmRule: dmRule,
        videoUrl: 'https://cdn.example/dp_01.mp4',
        seriesTitle: '斗破苍穹',
        episodeTitle: '第1集',
        runnerFactory: (_) => fakeRunner,
        loadDanmaku: (path, label) async {
          if (path == 'hiker://files/cache/danmu/TX_from_dp.xml') {
            return DanmakuMatchResult(
              items: DanmakuItem.parseXmlDanmaku('<i><d p="3.0,1,25,16777215,0">萧炎登场</d></i>'),
              sourceLabel: label,
            );
          }
          return null;
        },
      );

      expect(res, isNotNull);
      expect(res!.sourceLabel, 'dm盒子 · 腾X');
      expect(res.items.single.text, '萧炎登场');
      expect(fakeRunner.disposedOrRecycled, isTrue);
    });

    test('DanmakuPluginProvider prioritizes Stage 1 danmaku-provider before online matchers', () async {
      ContributionRegistry.instance.providers.unregisterByProvider('test-dm-app');
      ContributionRegistry.instance.providers.register(
        ContributedProviderDescriptor(
          id: 'dm-custom',
          providerId: 'test-dm-app',
          role: 'danmaku-provider',
          pipeline: 'custom',
          description: '本地优先弹幕源',
          customInvoker: (ctx) async => DanmakuMatchResult(
            items: DanmakuItem.parseXmlDanmaku('<i><d p="1.5,1,25,16777215,0">本地优先命中</d></i>'),
            sourceLabel: 'dm盒子优先源',
          ),
        ),
      );
      addTearDown(() => ContributionRegistry.instance.providers.unregisterByProvider('test-dm-app'));

      final res = await DanmakuPluginProvider.instance.loadDanmaku(
        videoUrl: 'https://cdn.example/unique_priority_check.mp4',
        seriesTitle: '吞噬星空测试片_${DateTime.now().microsecondsSinceEpoch}',
        episodeTitle: '第1集',
        bypassLocalCache: true,
      );

      expect(res, isNotNull);
      expect(res!.sourceLabel, 'dm盒子优先源');
      expect(res.items.single.text, '本地优先命中');
    });
  });
}

class _FakeDanmakuRunner extends HikerIsolateRunner {
  final List<RuleItem> shows;
  final List<RuleItem> episodes;
  final String resolvedPath;
  final String dmSharePath;
  bool disposedOrRecycled = false;

  _FakeDanmakuRunner({
    required super.rule,
    required this.shows,
    required this.episodes,
    required this.resolvedPath,
    required this.dmSharePath,
  });

  @override
  Future<void> initSandbox({
    required String currentUrl,
    int page = 1,
    String myCate = '',
    String input = '',
    String keyword = '',
    String myType = 'home',
    int? myIndex,
    Map<String, dynamic>? initialPageParams,
    bool prefetchUrl = true,
    String? initialHtml,
    List<RuleItem>? initialItems,
    Map<String, String>? initialVariablesOverride,
  }) async {}

  @override
  Future<List<RuleItem>> executeCode(String code, {bool fromAction = false}) async {
    if (code.contains('fetchShowEps')) return episodes;
    if (code.contains('downloadRouteEp1')) return [RuleItem(title: resolvedPath, url: resolvedPath)];
    if (code.contains('getVar("dm_share"')) return [RuleItem(title: dmSharePath, url: dmSharePath)];
    if (code.contains('search(input)')) return shows;
    return const [];
  }

  @override
  void recycleOrDispose() {
    disposedOrRecycled = true;
  }

  @override
  void dispose() {
    disposedOrRecycled = true;
  }
}

class _FakeLyricProvider implements OnlineLyricProvider {
  final List<LyricCandidate> _items;
  const _FakeLyricProvider(this._items);

  @override
  String get name => 'fake';

  @override
  String get label => '模拟源';

  @override
  Future<List<LyricCandidate>> search(CleanedTrackMeta meta, {int? durationSec, String? album}) async => _items;
}
