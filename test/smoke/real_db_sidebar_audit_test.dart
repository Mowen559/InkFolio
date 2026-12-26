import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/engine/episode_playlist_guard.dart';
import 'package:deepcloud_mobile/core/engine/netdisk_episode_cleaner.dart';
import 'package:deepcloud_mobile/core/rules/secret_space_service.dart';
import 'package:deepcloud_mobile/core/sync/cloud_sync_doc_models.dart';
import 'package:deepcloud_mobile/core/toolkits/capability_base_registry.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_accordion_sidebar.dart';
import 'package:deepcloud_mobile/presentation/pages/favorites/media_cover_thumbnail.dart';

/// 基于本机真实 SQLite 数据库快照的只读全链路审计测试（侧边栏各模块真实数据验证）
///
/// 安全约束：
/// - 始终将目标 `.db`（及 `-wal`/`-shm`）复制到临时目录后以 `readOnly: true` 打开，绝不修改实库；
/// - 仅在环境变量 `DEEPCLOUD_REAL_DB` 指定路径或本机存在默认 Debug 库时运行，CI 无库自动跳过；
/// - 严禁打印 token / cookie / password / credential / secret 等敏感内容。
String? _locateRealDb() {
  final fromEnv = Platform.environment['DEEPCLOUD_REAL_DB']?.trim();
  if (fromEnv != null && fromEnv.isNotEmpty && File(fromEnv).existsSync()) {
    return fromEnv;
  }
  const defaults = [
    'build/windows/x64/runner/Debug/data/databases/deepcloud_mobile.db',
    'D:/deepcloud/deepcloud/deepcloud-client/build/windows/x64/runner/Debug/data/databases/deepcloud_mobile.db',
  ];
  for (final candidate in defaults) {
    if (File(candidate).existsSync()) return candidate;
  }
  return null;
}

Directory _snapshotDb(String srcPath) {
  final tmpDir = Directory.systemTemp.createTempSync('dc_real_db_audit_');
  final baseName = p.basename(srcPath);
  File(srcPath).copySync(p.join(tmpDir.path, baseName));
  for (final suffix in ['-wal', '-shm']) {
    final side = File('$srcPath$suffix');
    if (side.existsSync()) {
      try {
        side.copySync(p.join(tmpDir.path, '$baseName$suffix'));
      } catch (_) {}
    }
  }
  return tmpDir;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final realDbPath = _locateRealDb();
  final skipReason = realDbPath == null ? '未检测到本机真实数据库（可设置 DEEPCLOUD_REAL_DB 指定路径）' : null;

  Directory? snapDir;
  Database? db;
  List<HikerRule> realRules = const [];

  setUpAll(() async {
    if (realDbPath == null) return;
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    snapDir = _snapshotDb(realDbPath);
    final snapFile = p.join(snapDir!.path, p.basename(realDbPath));
    db = await databaseFactoryFfi.openDatabase(
      snapFile,
      options: OpenDatabaseOptions(readOnly: true),
    );
    AppDatabase.instance.setDatabaseForTesting(db);
    CloudAuthService.instance.setSessionForTesting(
      loggedIn: false,
      offlineGuestMode: true,
      sessionHydrated: true,
    );
    realRules = await AppDatabase.instance.getAllRules();
  });

  tearDownAll(() async {
    AppDatabase.instance.setDatabaseForTesting(null);
    if (db != null) {
      await db!.close();
      db = null;
    }
    if (snapDir != null && snapDir!.existsSync()) {
      try {
        snapDir!.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  group('Real Local DB Sidebar Read-Only Audit', skip: skipReason, () {
    test('1. 数据库完整性与核心表行统计', () async {
      final integrity = await db!.rawQuery('PRAGMA integrity_check');
      expect(integrity.first.values.first, 'ok');

      final tables = await db!.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
      );
      final counts = <String, int>{};
      for (final row in tables) {
        final name = row['name'] as String;
        final res = await db!.rawQuery('SELECT COUNT(*) AS c FROM "$name"');
        counts[name] = (res.first['c'] as num?)?.toInt() ?? 0;
      }
      debugPrint('[RealDB] tables=${jsonEncode(counts)}');
      expect(counts.containsKey('hk_rules'), isTrue);
      expect(counts.containsKey('hk_history'), isTrue);
      expect(counts.containsKey('hk_favorites'), isTrue);
      expect(counts.containsKey('hk_downloads'), isTrue);
      expect(counts.containsKey('hk_storage'), isTrue);
    });

    test('2. 规则表（我的程序 / 能力底座 / 秘密空间）全量反序列化与健康审计', () async {
      final rawRows = await db!.query('hk_rules');
      final parseFailures = <String>[];
      final emptyTitles = <String>[];
      final badSourceJson = <String>[];
      final idSeen = <String>{};
      final duplicateIds = <String>[];

      for (final row in rawRows) {
        final id = '${row['id'] ?? ''}';
        if (!idSeen.add(id)) duplicateIds.add(id);
        try {
          final rule = HikerRule.fromMap(row);
          if (rule.title.trim().isEmpty) emptyTitles.add(id);
          final sj = rule.sourceJson?.trim() ?? '';
          if (sj.isNotEmpty) {
            try {
              jsonDecode(sj);
            } catch (e) {
              badSourceJson.add('${rule.title}(${e.runtimeType})');
            }
          }
        } catch (e) {
          parseFailures.add('$id:${e.runtimeType}');
        }
      }

      CapabilityBaseRegistry.instance.resetForTesting();
      final caps = CapabilityBaseRegistry.instance.buildSnapshots(realRules);
      final hiddenCount = realRules.where(CapabilityBaseRegistry.instance.isHiddenCapabilityRule).length;
      final secretVisible = SecretSpaceService.instance.filterVisibleRules(realRules).length;
      final deepApps = realRules.where((r) => r.isDeepApp).length;

      debugPrint(
        '[RealDB][Rules] total=${rawRows.length}, parsed=${realRules.length}, '
        'deepApps=$deepApps, capabilities=${caps.length}, hiddenCaps=$hiddenCount, '
        'secretVisible=$secretVisible, badSourceJson=${badSourceJson.length}',
      );
      if (badSourceJson.isNotEmpty) debugPrint('[RealDB][Rules] badSourceJson=$badSourceJson');

      expect(parseFailures, isEmpty, reason: '存在规则反序列化失败: $parseFailures');
      expect(duplicateIds, isEmpty, reason: '存在重复规则 ID: $duplicateIds');
      expect(emptyTitles, isEmpty, reason: '存在空标题规则: $emptyTitles');
      expect(badSourceJson, isEmpty, reason: '存在损坏的 sourceJson: $badSourceJson');
    });

    test('3. 最近浏览 / 播放足迹与剧集清洗/播放守卫真实样本审计', () async {
      final rows = await db!.query('hk_history', orderBy: 'update_time DESC');
      int emptyTitles = 0;
      int missingCovers = 0;
      int blockedEpisodes = 0;
      int parsedSnapshots = 0;
      int checkedEpisodes = 0;
      final sampleAnomalies = <String>[];

      for (final row in rows) {
        final seriesTitle = '${row['series_title'] ?? ''}'.trim();
        final epTitleRow = '${row['episode_title'] ?? ''}'.trim();
        final ruleTitle = '${row['rule_title'] ?? ''}'.trim();
        if (seriesTitle.isEmpty && epTitleRow.isEmpty) emptyTitles++;
        if (MediaCoverThumbnail.resolveCoverUrl(row).isEmpty) missingCovers++;

        final rawExtra = '${row['extra_json'] ?? ''}'.trim();
        if (rawExtra.startsWith('{')) {
          try {
            final extra = jsonDecode(rawExtra);
            if (extra is Map && extra['episodes'] is List) {
              parsedSnapshots++;
              for (final ep in extra['episodes'] as List) {
                if (ep is! Map) continue;
                final epTitle = '${ep['title'] ?? ''}';
                final epUrl = '${ep['url'] ?? ''}';
                checkedEpisodes++;
                final item = RuleItem(title: epTitle, url: epUrl);
                final meta = NetdiskEpisodeCleaner.parse(epTitle);
                if (EpisodePlaylistGuard.isBlockedNonMediaItem(item) &&
                    meta.kind == EpisodeMediaKind.episode) {
                  blockedEpisodes++;
                  if (sampleAnomalies.length < 10) {
                    sampleAnomalies.add('[$ruleTitle] "$epTitle"');
                  }
                }
              }
            }
          } catch (_) {}
        }
      }

      debugPrint(
        '[RealDB][History] rows=${rows.length}, emptyTitles=$emptyTitles, '
        'missingCovers=$missingCovers, snapshots=$parsedSnapshots, '
        'checkedEpisodes=$checkedEpisodes, falseBlockedEpisodes=$blockedEpisodes',
      );
      if (sampleAnomalies.isNotEmpty) {
        debugPrint('[RealDB][History] sampleAnomalies=$sampleAnomalies');
      }
      expect(emptyTitles, 0, reason: '真实历史存在空剧名且空集名条目');
      expect(blockedEpisodes, 0, reason: '真实历史分集中存在正片被播放守卫误拦: $sampleAnomalies');
    });

    test('4. 我的收藏全量校验与封面解析统计', () async {
      final rows = await db!.query('hk_favorites');
      int emptyTitles = 0;
      int missingCovers = 0;
      int orphanRules = 0;
      final ruleTitles = realRules.map((r) => r.title).toSet();

      for (final row in rows) {
        if ('${row['title'] ?? ''}'.trim().isEmpty) emptyTitles++;
        if (MediaCoverThumbnail.resolveCoverUrl(row).isEmpty) missingCovers++;
        final rt = '${row['rule_title'] ?? ''}'.trim();
        if (rt.isNotEmpty && !ruleTitles.contains(rt)) orphanRules++;
      }

      debugPrint(
        '[RealDB][Favorites] rows=${rows.length}, emptyTitles=$emptyTitles, '
        'missingCovers=$missingCovers, orphanRules=$orphanRules',
      );
      expect(emptyTitles, 0, reason: '收藏表存在空标题条目');
    });

    test('5. 离线缓存任务表统计与完整性校验', () async {
      final rows = await db!.query('hk_downloads');
      final byStatus = <String, int>{};
      int emptyTitles = 0;
      for (final row in rows) {
        final st = '${row['status'] ?? 'unknown'}';
        byStatus[st] = (byStatus[st] ?? 0) + 1;
        if ('${row['series_title'] ?? ''}'.trim().isEmpty &&
            '${row['episode_title'] ?? ''}'.trim().isEmpty) {
          emptyTitles++;
        }
      }
      debugPrint('[RealDB][Downloads] rows=${rows.length}, byStatus=${jsonEncode(byStatus)}, emptyTitles=$emptyTitles');
      expect(emptyTitles, 0, reason: '离线缓存表存在空标题任务');
    });

    test('6. 非敏感系统配置与云同步 Meta 解析验证（不含凭据）', () async {
      final rows = await db!.rawQuery(
        "SELECT storage_key, storage_value FROM hk_storage WHERE "
        "storage_key LIKE 'cloud_sync_doc_meta_%' OR storage_key LIKE 'sys_device_%' "
        "OR storage_key LIKE 'capability_%' OR storage_key LIKE 'slot_%'",
      );
      int syncMetaCount = 0;
      final badKeys = <String>[];
      for (final row in rows) {
        final key = '${row['storage_key'] ?? ''}';
        final val = '${row['storage_value'] ?? ''}';
        if (key.startsWith('cloud_sync_doc_meta_')) {
          syncMetaCount++;
          CloudSyncDocCodec.parseMeta(val);
        } else if (val.trim().startsWith('{') || val.trim().startsWith('[')) {
          try {
            jsonDecode(val);
          } catch (_) {
            badKeys.add(key);
          }
        }
      }
      debugPrint('[RealDB][Storage] checkedNonSensitiveKeys=${rows.length}, syncMeta=$syncMetaCount, badJsonKeys=$badKeys');
      expect(badKeys, isEmpty, reason: '存在损坏的非敏感配置 JSON 键: $badKeys');
    });

    testWidgets('7. 真实规则数据挂载 HikerAccordionSidebar 桌面/手机双视口零异常零溢出', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 426,
              height: 800,
              child: HikerAccordionSidebar(
                rules: realRules,
                currentRule: realRules.isNotEmpty ? realRules.first : null,
                onSelectRule: (_) {},
                onRefreshRules: () {},
                onOpenImport: () {},
                onOpenSettings: () {},
                onOpenSourceManagement: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.takeException(), isNull, reason: '首屏 history 挂载真实数据异常');

      for (final keyName in [
        'sidebar_nav_apps',
        'sidebar_nav_downloads',
        'sidebar_nav_capabilities',
        'sidebar_nav_more',
        'sidebar_nav_guide',
        'sidebar_nav_feedback',
        'sidebar_nav_sponsor',
        'sidebar_nav_history',
      ]) {
        final finder = find.byKey(ValueKey(keyName));
        if (finder.evaluate().isEmpty) continue;
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pump(const Duration(milliseconds: 250));
        expect(tester.takeException(), isNull, reason: '切换真实数据侧边栏页签 $keyName 出现异常/溢出');
      }

      // 窄屏手机视口验证
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 343,
              height: 800,
              child: HikerAccordionSidebar(
                rules: realRules,
                currentRule: realRules.isNotEmpty ? realRules.first : null,
                onSelectRule: (_) {},
                onRefreshRules: () {},
                onOpenImport: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.takeException(), isNull, reason: '手机 390dp 视口挂载真实数据侧边栏异常/溢出');
    });
  });
}
