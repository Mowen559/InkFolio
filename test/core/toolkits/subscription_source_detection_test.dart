import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/engine/drpy/drpy_local_runner.dart';
import 'package:deepcloud_mobile/core/toolkits/local_resource_import_service.dart';
import 'package:deepcloud_mobile/core/toolkits/neutral_drpy_local_helper.dart';
import 'package:deepcloud_mobile/core/toolkits/subscription_url_classifier.dart';
import 'package:deepcloud_mobile/core/toolkits/tvbox_live_parser.dart';
import 'package:deepcloud_mobile/core/toolkits/unified_source_domain.dart';
import 'package:deepcloud_mobile/core/toolkits/unified_source_ingestor.dart';

void main() {
  late Database db;
  late Directory tempRoot;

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
    tempRoot = await Directory.systemTemp.createTemp('sub_detect_');
  });

  tearDown(() async {
    DrpyLocalRunner.instance.debugSyncHttpOverride = null;
    await DrpyLocalRunner.instance.dispose();
    if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
    await db.close();
  });

  test('UnifiedSourceIngestor 准确区分 drpy2/FongMi JS 源与普通脚本', () {
    expect(
      UnifiedSourceIngestor.looksLikeDrpyOrFongMiJs(
        "var rule = { title: '测试站', host: 'https://demo.invalid', 一级: '.list li', 搜索: '*' };",
      ),
      isTrue,
    );
    expect(
      UnifiedSourceIngestor.looksLikeDrpyOrFongMiJs(
        "export default { home() {}, category() {}, play() {} };",
      ),
      isTrue,
    );
    expect(
      UnifiedSourceIngestor.looksLikeDrpyOrFongMiJs("console.log('just a script');"),
      isFalse,
    );
    expect(UnifiedSourceDomain.shortLabelForKind('tvbox_js'), 'JS源');
    expect(UnifiedSourceDomain.shortLabelForKind('tvbox_jar'), 'JAR源');
  });

  test('LocalResourceImportService 识别本地 .js 影视源并提示 .js.md5 校验文件', () async {
    final jsFile = File(p.join(tempRoot.path, 'demo_vod.js'))
      ..writeAsStringSync(r'''
export default {
  home() { return { class: [{ type_id: '1', type_name: '剧集' }], list: [{ vod_id: 'v1', vod_name: '本地JS源片' }] }; },
  category() { return { list: [] }; },
  detail(id) { return { list: [{ vod_id: id, vod_name: 'D' }] }; }
};
''');
    final md5File = File(p.join(tempRoot.path, 'index.js.md5'))..writeAsStringSync('abc123');

    final summary = await LocalResourceImportService.importPaths([jsFile.path, md5File.path]);
    expect(summary.importedResources, 1);
    expect(summary.notes.any((n) => n.contains('已识别 JS 影视源')), isTrue);
    expect(summary.notes.any((n) => n.contains('CatVod 猫源校验文件')), isTrue);
  });

  test('TvBoxLiveParser 识别 type:4 T4、drpy2 JS 与 index.js.md5 猫源项', () {
    final cfg = jsonEncode({
      'sites': [
        {'key': 't4_demo', 'name': 'T4远程站', 'type': 4, 'api': 'https://t4.invalid/api'},
        {'key': 'drpy_demo', 'name': 'DRPY站', 'type': 3, 'api': 'https://js.invalid/lib/drpy2.min.js', 'ext': 'https://js.invalid/js/demo.js'},
        {'key': 'cat_demo', 'name': '猫源站', 'type': 3, 'api': 'https://cat.invalid/index.js.md5'},
        {'key': 'jar_demo', 'name': 'JAR站', 'type': 3, 'api': 'csp_Demo'},
      ],
    });
    final parsed = TvBoxLiveParser.parseTvBoxConfigText(cfg, sourceLabel: '测试包');
    final byKey = {for (final e in parsed) e.title: e.kind};
    expect(byKey['T4远程站'], 'tvbox_cms');
    expect(byKey['DRPY站'], 'tvbox_js');
    expect(byKey['猫源站'], 'tvbox_cat');
    expect(byKey['JAR站'], 'tvbox_jar');
  });

  test('SubscriptionUrlClassifier 精准分类各类订阅 URL 与多仓 JSON', () async {
    expect(SubscriptionUrlClassifier.guessKindFromUrl('https://a.invalid/index.js.md5'), 'tvbox_cat');
    expect(SubscriptionUrlClassifier.guessKindFromUrl('https://a.invalid/spider.py?t=1'), 'tvbox_py');
    expect(SubscriptionUrlClassifier.guessKindFromUrl('https://a.invalid/live.m3u'), 'live_playlist');
    expect(SubscriptionUrlClassifier.guessKindFromUrl('https://a.invalid/sp.jar;md5;1234'), 'tvbox_jar');
    expect(SubscriptionUrlClassifier.guessKindFromUrl('https://a.invalid/api.php/provide/vod/'), 'tvbox_cms');

    final multi = await SubscriptionUrlClassifier.classifyAndBuild(
      'https://a.invalid/multi.json',
      rawText: jsonEncode({'urls': [{'name': '主线', 'url': 'https://a.invalid/one.json'}]}),
    );
    expect(multi.mode, 'multi_repo');
    expect(multi.multiRepos.length, 1);

    final jsRes = await SubscriptionUrlClassifier.classifyAndBuild(
      'https://a.invalid/vod.js',
      rawText: 'export default { home() {}, category() {}, play() {} };',
    );
    expect(jsRes.detectedKind, 'tvbox_js');
    expect(jsRes.entries.single.scriptCode, contains('export default'));
  });

  test('NeutralDrpyLocalHelper.tryRunCatalogStage 直通自有底座执行 tvbox_js', () async {
    final entry = (await SubscriptionUrlClassifier.classifyAndBuild(
      'https://a.invalid/local_vod.js',
      rawText: r'''
export default {
  home() { return { class: [{ type_id: 'm', type_name: '电影' }], list: [{ vod_id: '9', vod_name: '直通成功' }] }; },
  category() { return { list: [] }; }
};
''',
    )).entries.single;
    final res = await NeutralDrpyLocalHelper.tryRunCatalogStage(entry, stage: 'home', step: const {});
    expect(res.handled, isTrue);
    expect(res.data['list'][0]['vod_name'], '直通成功');
  });
}
