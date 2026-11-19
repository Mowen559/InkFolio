import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/player/audio_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('播放器断点续播与历史回溯数据库测试', () {
    late AppDatabase appDb;
    late Database rawDb;

    setUp(() async {
      rawDb = await databaseFactory.openDatabase(inMemoryDatabasePath);
      await rawDb.execute('''
        CREATE TABLE hk_history (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          rule_title TEXT,
          series_title TEXT,
          episode_title TEXT,
          detail_url TEXT,
          video_url TEXT,
          pic_url TEXT,
          progress INTEGER,
          duration INTEGER,
          update_time INTEGER
        );
      ''');
      appDb = AppDatabase.instance;
      appDb.setDatabaseForTesting(rawDb);
    });

    tearDown(() async {
      await rawDb.close();
    });

    test('精确匹配 detail_url 和集数标题应准确回溯播放进度', () async {
      await appDb.recordHistory(
        ruleTitle: '测试规则',
        seriesTitle: '狂飙',
        episodeTitle: '第1集',
        detailUrl: 'https://example.com/detail/1001',
        videoUrl: 'https://example.com/play/1.m3u8',
        progress: 360,
        duration: 2400,
      );

      final progress = await appDb.getPlaybackProgress(
        'https://example.com/play/1_new_token.m3u8',
        detailUrl: 'https://example.com/detail/1001',
        episodeTitle: '第1集',
      );

      expect(progress, equals(360));
    });

    test('带 @rule= 参数清洗前后的 detail_url 能够双向容错回溯断点', () async {
      // 场景 1：数据库中存储的是带 @rule= 的原始链接，查询时使用剥离后的纯净 URL
      await appDb.recordHistory(
        ruleTitle: '测试规则',
        seriesTitle: '三体',
        episodeTitle: '第02集',
        detailUrl: 'https://example.com/detail/santi@rule=影视规则V2',
        videoUrl: 'https://example.com/play/santi_02.m3u8',
        progress: 520,
        duration: 2700,
      );

      final progressFromClean = await appDb.getPlaybackProgress(
        '',
        detailUrl: 'https://example.com/detail/santi',
        episodeTitle: '第02集',
      );

      expect(progressFromClean, equals(520));

      // 场景 2：数据库中存的是纯净 URL，查询时传入带 @rule= 的 URL
      await appDb.recordHistory(
        ruleTitle: '测试规则',
        seriesTitle: '狂飙',
        episodeTitle: '第3集',
        detailUrl: 'https://example.com/detail/kuangbiao',
        videoUrl: 'https://example.com/play/kb_03.m3u8',
        progress: 880,
        duration: 2600,
      );

      final progressFromRaw = await appDb.getPlaybackProgress(
        '',
        detailUrl: 'https://example.com/detail/kuangbiao@rule=测试',
        episodeTitle: '第3集',
      );

      expect(progressFromRaw, equals(880));
    });
  });

  group('音频服务后台恢复韧性测试', () {
    test('syncOnResume 不会在未播放时抛出异常且能安全自愈', () {
      final audio = AudioService.instance;
      expect(() => audio.syncOnResume(), returnsNormally);
    });
  });
}
