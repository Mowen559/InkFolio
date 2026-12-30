import 'dart:convert';
import 'package:deepcloud_mobile/core/history/canonical_media_identity.dart';
import 'package:deepcloud_mobile/core/history/history_episode_matcher.dart';
import 'package:deepcloud_mobile/core/history/history_resume_storage_helper.dart';
import 'package:deepcloud_mobile/core/player/line_health_memory.dart';
import 'package:deepcloud_mobile/core/player/multi_line_tab_cache.dart';
import 'package:deepcloud_mobile/presentation/pages/detail/detail_auto_play_resolver.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() {
    TmdbWorkAliasStore.instance.clearForTest();
    LineHealthMemory.instance.clear();
  });

  group('1A & 5A: Canonical Media Identity, Season Normalization & TMDB Alias Guard', () {
    test('unifies season tags in series title and episode title into S{season}-E{ep}', () {
      final w1 = CanonicalMediaIdentity.parseWorkAndSeason('庆余年 第二季 (2024) 4K');
      final w2 = CanonicalMediaIdentity.parseWorkAndSeason('庆余年2');
      final w3 = CanonicalMediaIdentity.parseWorkAndSeason('庆余年');

      expect(w1.workKey, '庆余年');
      expect(w1.season, 2);
      expect(w1.year, 2024);
      expect(w2.workKey, '庆余年');
      expect(w2.season, 2);
      expect(w3.workKey, '庆余年');
      expect(w3.season, isNull);

      expect(
        CanonicalMediaIdentity.normalizeCanonicalEpisodeKey('第03集', seriesSeason: w1.season),
        'S2-E3',
      );
      expect(
        CanonicalMediaIdentity.normalizeCanonicalEpisodeKey('S02E03', seriesSeason: w3.season),
        'S2-E3',
      );
      expect(CanonicalMediaIdentity.normalizeCanonicalEpisodeKey('EP03'), 'S1-E3');
      expect(CanonicalMediaIdentity.normalizeCanonicalEpisodeKey('03-4K'), 'S1-E3');
      expect(CanonicalMediaIdentity.normalizeCanonicalEpisodeKey('S1-E3'), 'S1-E3');
      expect(CanonicalMediaIdentity.normalizeCanonicalEpisodeKey('第3集 番外'), 'S1-E3_番外');
      expect(CanonicalMediaIdentity.normalizeCanonicalEpisodeKey('HD国语'), 'MOVIE_MAIN');
      expect(CanonicalMediaIdentity.compatibleEpisodeKeys('S1-E3'), ['S1-E3', '3']);
    });

    test('protects numeric titles like 749局 and 2012 from season mis-extraction', () {
      final w1 = CanonicalMediaIdentity.parseWorkAndSeason('749局');
      final w2 = CanonicalMediaIdentity.parseWorkAndSeason('2012');
      expect(w1.workKey, '749局');
      expect(w1.season, isNull);
      expect(w2.workKey, '2012');
      expect(w2.season, isNull);
    });

    test('TMDB alias validator rejects movie-vs-TV and year mismatch collisions', () async {
      final mem = <String, String>{};
      final okTv = await TmdbWorkAliasStore.instance.bindAlias(
        canonicalWorkKey: '三体',
        tmdbMediaType: 'tv',
        tmdbId: '108545',
        workMediaKind: 'tv',
        tmdbYear: 2023,
        workYear: 2023,
        getVar: (k) async => mem[k],
        putVar: (k, v) async => mem[k] = v,
      );
      expect(okTv, isTrue);
      expect(TmdbWorkAliasStore.instance.peekTmdbAlias('三体'), 'tmdb:tv:108545');

      final badMovieOnTv = await TmdbWorkAliasStore.instance.bindAlias(
        canonicalWorkKey: '三体',
        tmdbMediaType: 'movie',
        tmdbId: '99999',
        workMediaKind: 'tv',
        getVar: (k) async => mem[k],
        putVar: (k, v) async => mem[k] = v,
      );
      expect(badMovieOnTv, isFalse);

      final badYear = await TmdbWorkAliasStore.instance.bindAlias(
        canonicalWorkKey: '射雕英雄传',
        tmdbMediaType: 'tv',
        tmdbId: '12345',
        workMediaKind: 'tv',
        tmdbYear: 1983,
        workYear: 2024,
        getVar: (k) async => mem[k],
        putVar: (k, v) async => mem[k] = v,
      );
      expect(badYear, isFalse);
    });

    test('HistoryEpisodeMatcher bridges aggregated EP03 / 03 / S1-E3 seamlessly', () {
      final episodes = [
        {'title': '01', 'url': 'https://a.example/1.m3u8'},
        {'title': '02', 'url': 'https://a.example/2.m3u8'},
        {'title': '03', 'url': 'https://a.example/3.m3u8'},
      ];
      expect(
        HistoryEpisodeMatcher.findBestEpisodeIndex(episodes, episodeTitle: 'EP03'),
        2,
      );
      expect(
        HistoryEpisodeMatcher.findBestEpisodeIndex(episodes, episodeKey: 'S1-E3'),
        2,
      );
    });
  });

  group('2A, 3A & 4A: Completed Auto-Advance, Duration Alignment & 30s Pointer Guard', () {
    test('2A: completed episode advances resume target to next episode at 00:00', () async {
      final episodes = [
        {'title': '第1集', 'url': 'https://a.example/1.m3u8'},
        {'title': '第2集', 'url': 'https://a.example/2.m3u8'},
        {'title': '第3集', 'url': 'https://a.example/3.m3u8'},
      ];

      final nextTarget = await DetailAutoPlayResolver.resolveDetailTarget(
        ruleTitle: '测试源',
        detailUrl: 'https://a.example/detail/1',
        seriesTitle: '仙逆',
        episodes: episodes,
        findMatchingEpisodeIndex: (_, __) => -1,
        historyLookupOverride: (_, __) async => {
          'episode_title': 'EP02',
          'episode_key': 'S1-E2',
          'progress': 0,
          'duration': 2400,
          'completed': true,
        },
      );
      expect(nextTarget, isNotNull);
      expect(nextTarget!.episodeIndex, 2);
      expect(nextTarget.autoAdvancedNext, isTrue);
      expect(nextTarget.initialPosition, isNull);

      final lastTarget = await DetailAutoPlayResolver.resolveDetailTarget(
        ruleTitle: '测试源',
        detailUrl: 'https://a.example/detail/1',
        seriesTitle: '仙逆',
        episodes: episodes,
        findMatchingEpisodeIndex: (_, __) => -1,
        historyLookupOverride: (_, __) async => {
          'episode_title': '第3集',
          'episode_key': 'S1-E3',
          'progress': 0,
          'duration': 2400,
          'completed': true,
        },
      );
      expect(lastTarget, isNotNull);
      expect(lastTarget!.episodeIndex, 2);
      expect(lastTarget.finishedLatest, isTrue);
      expect(lastTarget.autoAdvancedNext, isFalse);
    });

    test('3A: aligns exact seconds when delta <= 30s and proportional ratio when delta > 30s', () {
      final exact = CanonicalMediaIdentity.alignCrossSourceResumeSeconds(
        savedProgress: 600,
        savedDuration: 2700,
        currentDuration: 2720,
      );
      expect(exact.targetSeconds, 600);
      expect(exact.alignedByRatio, isFalse);

      final proportional = CanonicalMediaIdentity.alignCrossSourceResumeSeconds(
        savedProgress: 1350,
        savedDuration: 2700,
        currentDuration: 2820,
      );
      expect(proportional.targetSeconds, 1410);
      expect(proportional.alignedByRatio, isTrue);
    });

    test('4A & 3A guards: <30s peek does not hijack main pointer and <15s does not overwrite high progress', () {
      expect(
        CanonicalMediaIdentity.shouldUpdatePrimarySeriesPointer(
          watchedSeconds: 18,
          isSameEpisode: false,
          completed: false,
          allowReset: false,
          hasExistingPointer: true,
        ),
        isFalse,
      );
      expect(
        CanonicalMediaIdentity.shouldUpdatePrimarySeriesPointer(
          watchedSeconds: 35,
          isSameEpisode: false,
          completed: false,
          allowReset: false,
          hasExistingPointer: true,
        ),
        isTrue,
      );
      expect(
        CanonicalMediaIdentity.shouldBlockCrossSourceLowOverwrite(
          incomingProgress: 8,
          existingProgress: 600,
          isSameEpisode: true,
          allowReset: false,
        ),
        isTrue,
      );
    });

    test('HistoryResumeStorageHelper writes canonical + legacy keys and decodes completed state', () async {
      final kv = <String, String>{};
      await HistoryResumeStorageHelper.writePerEpisodePos(
        putVar: (k, v) async => kv[k] = v,
        detailUrl: 'https://site.example/vod/123',
        seriesTitle: '庆余年 第二季',
        episodeTitle: 'EP03',
        cleanEpisodeTitle: 'EP03',
        progress: 0,
        duration: 2700,
        updateTime: 1700000000000,
        completed: true,
      );
      final canonKey = HistoryResumeStorageHelper.canonicalDetailEpisodeKey(
        'https://site.example/vod/123',
        'S2-E3',
      );
      expect(kv.containsKey(canonKey), isTrue);
      final snap = HistoryResumeStorageHelper.decodePosPayload(kv[canonKey]);
      expect(snap?.completed, isTrue);
      expect(snap?.duration, 2700);
    });
  });

  group('Persistent LineHealthMemory & Expired MultiLineTabCache Cleanup', () {
    test('persists bounded profile, decays scores, auto-rehabilitates 7d failures, and caps per-rule entries', () async {
      var fakeNow = DateTime(2026, 12, 1, 12, 0);
      final kv = <String, String>{};

      LineHealthMemory.instance.configureForTest(
        read: (k) async => kv[k],
        write: (k, v) async => kv[k] = v,
        now: () => fakeNow,
      );

      LineHealthMemory.instance.recordFailure(ruleTitle: 'R1', lineLabel: '坏线', url: 'https://bad.example/1.m3u8');
      LineHealthMemory.instance.recordSuccess(ruleTitle: 'R1', lineLabel: '真4K', url: 'https://ok.example/4k.m3u8', latencyMs: 250);
      LineHealthMemory.instance.recordMeasuredResolution(
        ruleTitle: 'R1',
        lineLabel: '真4K',
        url: 'https://ok.example/4k.m3u8',
        width: 3840,
        height: 2160,
      );
      await LineHealthMemory.instance.persistNow();
      expect(kv[LineHealthMemory.storageKey], isNotNull);

      // Fresh: failure penalized, 4K boosted 100%
      expect(LineHealthMemory.instance.scoreBonus(ruleTitle: 'R1', lineLabel: '坏线', url: 'https://bad.example/1.m3u8'), -600);
      final fresh4k = LineHealthMemory.instance.scoreBonus(ruleTitle: 'R1', lineLabel: '真4K', url: 'https://ok.example/4k.m3u8');
      expect(fresh4k, 1050);

      // Reload after 8 days: failed line rehabilitated (0), 4K decayed to 50%
      fakeNow = fakeNow.add(const Duration(days: 8));
      LineHealthMemory.instance.configureForTest(
        read: (k) async => kv[k],
        write: (k, v) async => kv[k] = v,
        now: () => fakeNow,
      );
      await LineHealthMemory.instance.ensureLoaded();
      expect(LineHealthMemory.instance.scoreBonus(ruleTitle: 'R1', lineLabel: '坏线', url: 'https://bad.example/1.m3u8'), 0);
      expect(LineHealthMemory.instance.scoreBonus(ruleTitle: 'R1', lineLabel: '真4K', url: 'https://ok.example/4k.m3u8'), (fresh4k * 0.5).round());

      // Per-rule cap = 24
      for (int i = 0; i < 30; i++) {
        LineHealthMemory.instance.recordSuccess(ruleTitle: 'BigRule', lineLabel: 'L$i', url: 'https://h$i.example/a.m3u8');
      }
      expect(LineHealthMemory.instance.recordCount, lessThanOrEqualTo(25));
    });

    test('MultiLineTabCache.pruneExpiredSnapshots deletes stale entries while keeping fresh ones', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final deleted = <String>[];
      final removed = await MultiLineTabCache.pruneExpiredSnapshots(
        loadByPrefixOverride: (_) async => {
          '__dc_tab_agg_v1_stale': jsonEncode({'ts': now - const Duration(hours: 8).inMilliseconds}),
          '__dc_tab_agg_v1_fresh': jsonEncode({'ts': now - const Duration(hours: 1).inMilliseconds}),
        },
        deleteKeyOverride: (k) async => deleted.add(k),
      );
      expect(removed, 1);
      expect(deleted, ['__dc_tab_agg_v1_stale']);
    });
  });
}
