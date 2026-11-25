import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/player/player_skip_intro_outro.dart';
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
}
