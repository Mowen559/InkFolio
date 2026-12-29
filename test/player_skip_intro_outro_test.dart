import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/player/player_skip_intro_outro.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_skip_settings_section.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_tv_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Database appDb;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    appDb = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 8,
        onCreate: DatabaseSchemaMigrator.createDB,
      ),
    );
    AppDatabase.instance.setDatabaseForTesting(appDb);
  });

  tearDown(() async {
    AppDatabase.instance.setDatabaseForTesting(null);
    await appDb.close();
  });

  test('normalizes series titles across sources and persists intro/outro rules', () async {
    const rule = SeriesSkipRule(
      seriesKey: '',
      seriesName: '凡人修仙传 [4K国语] 第01集',
      introSeconds: 95,
      outroSeconds: 110,
      updatedAt: 1700000000000,
    );

    final saved = await PlayerSkipRepository.saveRule(
      rule,
      detailUrl: 'https://source-a.example.com/vod/1001',
    );
    expect(saved, isNotNull);
    expect(saved!.introSeconds, 95);
    expect(saved.outroSeconds, 110);

    // Different source & different episode suffix still hits the same series rule
    final loadedFromAnotherSource = await PlayerSkipRepository.loadRule(
      seriesTitle: '凡人修仙传 (2024) 第18集',
      detailUrl: 'https://source-b.example.com/vod/9999',
    );
    expect(loadedFromAnotherSource, isNotNull);
    expect(loadedFromAnotherSource!.introSeconds, 95);
    expect(loadedFromAnotherSource.outroSeconds, 110);

    // Clear removes both keys
    await PlayerSkipRepository.clearRule(
      seriesTitle: '凡人修仙传',
      detailUrl: 'https://source-a.example.com/vod/1001',
    );
    final afterClear = await PlayerSkipRepository.loadRule(
      seriesTitle: '凡人修仙传',
      detailUrl: 'https://source-a.example.com/vod/1001',
    );
    expect(afterClear, isNull);
  });

  test('auto-skips intro once per episode and respects watch-history resume point', () {
    final ctrl = PlayerSkipEpisodeController()
      ..rule = const SeriesSkipRule(
        seriesKey: 'k',
        seriesName: '三体',
        introSeconds: 90,
        outroSeconds: 100,
        updatedAt: 1,
      );

    // When a watch-history resume target exists, intro auto-skip must NOT override it
    final blockedByResume = ctrl.evaluateAutoSkipIntro(
      position: const Duration(seconds: 2),
      duration: const Duration(minutes: 45),
      hasResumePosition: true,
      isUserSeeking: false,
      isResumePending: false,
      isResolvingSource: false,
      hasRenderedFirstFrame: true,
    );
    expect(blockedByResume, isNull);

    // Fresh episode without resume skips to 01:30
    final firstSkip = ctrl.evaluateAutoSkipIntro(
      position: const Duration(seconds: 2),
      duration: const Duration(minutes: 45),
      hasResumePosition: false,
      isUserSeeking: false,
      isResumePending: false,
      isResolvingSource: false,
      hasRenderedFirstFrame: true,
    );
    expect(firstSkip, const Duration(seconds: 90));

    // Manual seek back to 00:10 in the same episode must NOT force-skip again
    final secondCheck = ctrl.evaluateAutoSkipIntro(
      position: const Duration(seconds: 10),
      duration: const Duration(minutes: 45),
      hasResumePosition: false,
      isUserSeeking: false,
      isResumePending: false,
      isResolvingSource: false,
      hasRenderedFirstFrame: true,
    );
    expect(secondCheck, isNull);

    // Switching to next episode resets per-episode guard while preserving rule
    ctrl.resetForNewEpisode();
    final nextEpSkip = ctrl.evaluateAutoSkipIntro(
      position: const Duration(seconds: 1),
      duration: const Duration(minutes: 45),
      hasResumePosition: false,
      isUserSeeking: false,
      isResumePending: false,
      isResolvingSource: false,
      hasRenderedFirstFrame: true,
    );
    expect(nextEpSkip, const Duration(seconds: 90));
  });

  test('auto-skips outro once per episode and validates quick-pill windows', () {
    const rule = SeriesSkipRule(
      seriesKey: 'k',
      seriesName: '灵笼',
      introSeconds: 85,
      outroSeconds: 120,
      updatedAt: 1,
    );
    final ctrl = PlayerSkipEpisodeController()..rule = rule;

    // Still before outro threshold (remaining 200s > 120s)
    expect(
      ctrl.evaluateAutoSkipOutro(
        position: const Duration(seconds: 2500),
        duration: const Duration(seconds: 2700),
        isUserSeeking: false,
        isResumePending: false,
        isResolvingSource: false,
      ),
      isFalse,
    );

    // Enters outro threshold (remaining 115s <= 120s) -> triggers once
    expect(
      ctrl.evaluateAutoSkipOutro(
        position: const Duration(seconds: 2585),
        duration: const Duration(seconds: 2700),
        isUserSeeking: false,
        isResumePending: false,
        isResolvingSource: false,
      ),
      isTrue,
    );

    // Does not trigger a second time in the same episode
    expect(
      ctrl.evaluateAutoSkipOutro(
        position: const Duration(seconds: 2590),
        duration: const Duration(seconds: 2700),
        isUserSeeking: false,
        isResumePending: false,
        isResolvingSource: false,
      ),
      isFalse,
    );

    // Quick pill visibility checks
    expect(PlayerSkipEpisodeController.shouldShowQuickIntroPill(const Duration(seconds: 60), const Duration(minutes: 45)), isTrue);
    expect(PlayerSkipEpisodeController.shouldShowQuickIntroPill(const Duration(minutes: 20), const Duration(minutes: 45)), isFalse);
    expect(PlayerSkipEpisodeController.shouldShowQuickOutroPill(const Duration(seconds: 2580), const Duration(seconds: 2700), rule: rule), isTrue);
    expect(PlayerSkipEpisodeController.shouldShowQuickOutroPill(const Duration(seconds: 1200), const Duration(seconds: 2700), rule: rule), isFalse);
  });

  test('supports clearing intro or outro independently without dropping the other', () async {
    const rule = SeriesSkipRule(
      seriesKey: '',
      seriesName: '庆余年 第二季',
      introSeconds: 90,
      outroSeconds: 120,
      updatedAt: 1700000000000,
    );
    await PlayerSkipRepository.saveRule(rule, detailUrl: 'https://src.example.com/qyn');

    // Clear intro only -> outro stays persisted
    final afterClearIntro = await PlayerSkipRepository.saveRule(
      rule.copyWith(clearIntro: true),
      detailUrl: 'https://src.example.com/qyn',
    );
    expect(afterClearIntro, isNotNull);
    expect(afterClearIntro!.introSeconds, isNull);
    expect(afterClearIntro.outroSeconds, 120);

    final reloaded = await PlayerSkipRepository.loadRule(
      seriesTitle: '庆余年 第二季',
      detailUrl: 'https://src.example.com/qyn',
    );
    expect(reloaded?.introSeconds, isNull);
    expect(reloaded?.outroSeconds, 120);

    // Clear remaining outro -> entire record is deleted
    final afterClearBoth = await PlayerSkipRepository.saveRule(
      reloaded!.copyWith(clearOutro: true),
      detailUrl: 'https://src.example.com/qyn',
    );
    expect(afterClearBoth, isNull);
    expect(
      await PlayerSkipRepository.loadRule(
        seriesTitle: '庆余年 第二季',
        detailUrl: 'https://src.example.com/qyn',
      ),
      isNull,
    );
  });

  testWidgets('PlayerSkipSettingsSection clears intro and outro separately without overflow on narrow screen', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final emitted = <SeriesSkipRule?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: PlayerSkipSettingsSection(
              seriesName: '庆余年',
              initialRule: const SeriesSkipRule(
                seriesKey: 'k',
                seriesName: '庆余年',
                introSeconds: 90,
                outroSeconds: 100,
                updatedAt: 1,
              ),
              currentPosition: const Duration(seconds: 45),
              totalDuration: const Duration(minutes: 45),
              onRuleChanged: emitted.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('skip-clear-all')), findsOneWidget);
    expect(find.byKey(const ValueKey('skip-clear-intro')), findsOneWidget);
    expect(find.byKey(const ValueKey('skip-clear-outro')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('skip-clear-intro')));
    await tester.pumpAndSettle();
    expect(emitted.last, isNotNull);
    expect(emitted.last!.introSeconds, isNull);
    expect(emitted.last!.outroSeconds, 100);
    expect(find.byKey(const ValueKey('skip-clear-all')), findsNothing);
    expect(find.byKey(const ValueKey('skip-clear-intro')), findsNothing);
    expect(find.byKey(const ValueKey('skip-clear-outro')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('skip-clear-outro')));
    await tester.pumpAndSettle();
    expect(emitted.last, isNull);
    expect(find.byKey(const ValueKey('skip-clear-outro')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('showTvPlayerSettings clears intro and outro independently', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final emitted = <SeriesSkipRule?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showTvPlayerSettings(
                context: context,
                m3u8Tracks: const [],
                currentTrack: null,
                playbackRate: 1.0,
                fitMode: BoxFit.contain,
                systemPipSupported: false,
                danmakuEnabled: true,
                onOpenDownload: () {},
                onSelectTrack: (_) {},
                onSelectPlaybackRate: (_) {},
                onSelectFitMode: (_) {},
                onOpenDanmakuSettings: () {},
                onEnterInAppPip: () {},
                onEnterSystemPip: () {},
                seriesName: '三体',
                skipRule: const SeriesSkipRule(
                  seriesKey: 'k',
                  seriesName: '三体',
                  introSeconds: 90,
                  outroSeconds: 110,
                  updatedAt: 1,
                ),
                onSkipRuleChanged: emitted.add,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('更多'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('清除片头记忆'));
    await tester.tap(find.text('清除片头记忆'));
    await tester.pumpAndSettle();
    expect(emitted.last, isNotNull);
    expect(emitted.last!.introSeconds, isNull);
    expect(emitted.last!.outroSeconds, 110);

    await tester.ensureVisible(find.text('清除片尾记忆'));
    await tester.tap(find.text('清除片尾记忆'));
    await tester.pumpAndSettle();
    expect(emitted.last, isNull);
    expect(tester.takeException(), isNull);
  });
}
