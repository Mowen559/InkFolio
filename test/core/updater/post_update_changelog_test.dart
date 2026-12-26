import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/config/app_settings.dart';
import 'package:deepcloud_mobile/core/updater/changelog_parser.dart';
import 'package:deepcloud_mobile/presentation/components/post_update_changelog_gate.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/post_update_changelog_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ChangelogParser 与资产同步校验', () {
    test('根目录 CHANGELOG.md 与客户端内置 assets/CHANGELOG.md 保持完全一致', () {
      final assetFile = File('assets/CHANGELOG.md');
      final rootFile = File('../CHANGELOG.md');
      expect(assetFile.existsSync(), isTrue);
      expect(rootFile.existsSync(), isTrue);
      expect(assetFile.readAsStringSync(), equals(rootFile.readAsStringSync()));
    });

    test('同时解析版本节与按周历史归档', () {
      final content = File('assets/CHANGELOG.md').readAsStringSync();
      final sections = ChangelogParser.parse(content);
      expect(sections.length, greaterThanOrEqualTo(3));

      final versions = sections.where((s) => s.isVersion).toList();
      final weeks = sections.where((s) => !s.isVersion).toList();
      expect(versions.first.versionTag, 'v1.1.1');
      expect(versions.first.dateHint, '2026-12-24');
      expect(versions.any((v) => v.versionTag == 'v1.1.0'), isTrue);
      expect(weeks, isNotEmpty);

      for (final sec in sections) {
        expect(sec.days, isNotEmpty);
        for (final day in sec.days) {
          expect(day.dateLabel, isNotEmpty);
          expect(day.entries, isNotEmpty);
          for (final entry in day.entries) {
            expect(entry.title, isNotEmpty);
            expect(entry.summary, isNotEmpty);
          }
        }
      }
    });
  });

  group('PostUpdateChangelogGate 与版本/按周切换弹窗', () {
    late Map<String, String> memoryPrefs;

    setUp(() async {
      memoryPrefs = <String, String>{};
      AppSettings.debugVarWriterOverride = (k, v) async => memoryPrefs[k] = v;
      await AppSettings.instance.setUserAgreementStateForTest(
        version: AppSettings.currentUserAgreementVersion,
        acceptedAt: '2026-12-08T00:00:00Z',
        lastSeenVersion: '',
        persist: true,
      );
    });

    tearDown(() {
      AppSettings.debugVarWriterOverride = null;
    });

    testWidgets('默认只展示最新一版，点击查看更多后可按版本和按周切换', (tester) async {
      const sampleMd = '''
## v1.1.1（2026-12-24）
### 新增
- **JS 源**：支持本地运行。

## v1.1.0（2026-12-12）
### 修复
- **防卡死**：修复切源卡死。

## 2026-12 第1周（12-01 ~ 12-07）
### 12-07
- **音效均衡器**：新增 10 段音效。
''';
      var currentVersion = 'v1.1.1';

      Future<void> pumpGate(Key key) async {
        final navKey = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          MaterialApp(
            key: key,
            navigatorKey: navKey,
            builder: (context, child) => PostUpdateChangelogGate(
              navigatorKey: navKey,
              enableInTests: true,
              versionLoader: () async => currentVersion,
              markdownLoader: () async => sampleMd,
              child: child ?? const SizedBox.shrink(),
            ),
            home: const Scaffold(body: Text('home')),
          ),
        );
        await tester.pumpAndSettle();
      }

      await pumpGate(const ValueKey('launch-1'));
      expect(find.byType(PostUpdateChangelogDialog), findsOneWidget);
      expect(find.text('v1.1.1'), findsOneWidget);
      expect(find.textContaining('支持本地运行'), findsOneWidget);
      // 默认不展示历史版本/周内容与选择器
      expect(find.textContaining('修复切源卡死'), findsNothing);
      expect(find.text('v1.1.0'), findsNothing);

      // 点击查看更多展开版本/按周选择器
      await tester.tap(find.text('查看更多'));
      await tester.pumpAndSettle();
      expect(find.text('版本'), findsOneWidget);
      expect(find.text('按周'), findsOneWidget);
      expect(find.text('v1.1.0'), findsOneWidget);

      // 切换到旧版本 v1.1.0
      await tester.tap(find.text('v1.1.0'));
      await tester.pumpAndSettle();
      expect(find.textContaining('修复切源卡死'), findsOneWidget);

      // 切换到无版本号历史周
      await tester.tap(find.text('2026-12 第1周（12-01 ~ 12-07）'));
      await tester.pumpAndSettle();
      expect(find.textContaining('新增 10 段音效'), findsOneWidget);

      // 关闭后同版本不再弹出，升级后再弹
      await tester.tap(find.text('我知道了'));
      await tester.pumpAndSettle();
      expect(AppSettings.instance.lastSeenAppVersion, 'v1.1.1');

      await pumpGate(const ValueKey('launch-2'));
      expect(find.byType(PostUpdateChangelogDialog), findsNothing);

      currentVersion = 'v1.1.2';
      await pumpGate(const ValueKey('launch-3'));
      expect(find.byType(PostUpdateChangelogDialog), findsOneWidget);
    });

    testWidgets('未同意用户协议时不弹出更新日志', (tester) async {
      await AppSettings.instance.setUserAgreementStateForTest(
        version: '',
        acceptedAt: '',
        lastSeenVersion: '',
        persist: true,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: PostUpdateChangelogGate(
            enableInTests: true,
            versionLoader: () async => 'v1.1.1',
            markdownLoader: () async => '## 2026-12 第2周\n### 12-08\n- **核心**：测试。',
            child: const Scaffold(body: Text('home')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PostUpdateChangelogDialog), findsNothing);
    });
  });
}
