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

    test('按周大周期与天小周期正确解析一句话更新条目', () {
      final content = File('assets/CHANGELOG.md').readAsStringSync();
      final weeks = ChangelogParser.parse(content);
      expect(weeks.length, greaterThanOrEqualTo(4));
      expect(weeks.first.weekLabel, contains('第4周'));
      expect(weeks.first.days.first.dateLabel, '12-22');
      expect(weeks.any((w) => w.days.any((d) => d.dateLabel == '12-08')), isTrue);
      for (final week in weeks) {
        expect(week.days, isNotEmpty);
        for (final day in week.days) {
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

  group('PostUpdateChangelogGate 版本升级单次弹窗回归测试', () {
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

    testWidgets('更新到新版本首次启动自动弹出一次，确认后同版本不再弹出，再升级新版本再次弹出',
        (tester) async {
      const sampleMd = '''
## 2026-12 第2周（12-08 ~ 12-14）
### 12-08
- **防卡死治理**：修复播放器与桥接卡死问题。

## 2026-12 第1周（12-01 ~ 12-07）
### 12-07
- **音效均衡器**：新增音乐 10 段音效均衡器。
''';
      var currentVersion = 'v1.0.7+2022';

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

      // 1) 更新到 v1.0.7+2022：首次启动自动弹出，默认显示本周，历史周折叠
      await pumpGate(const ValueKey('launch-1'));
      expect(find.byType(PostUpdateChangelogDialog), findsOneWidget);
      expect(find.text('当前版本 v1.0.7+2022'), findsOneWidget);
      expect(find.textContaining('修复播放器与桥接卡死问题'), findsOneWidget);
      expect(find.textContaining('新增音乐 10 段音效均衡器'), findsNothing);

      // 展开历史周后可见旧周详情
      await tester.tap(find.text('2026-12 第1周（12-01 ~ 12-07）'));
      await tester.pumpAndSettle();
      expect(find.textContaining('新增音乐 10 段音效均衡器'), findsOneWidget);

      // 点击确认关闭，记录已读版本
      await tester.tap(find.text('我知道了'));
      await tester.pumpAndSettle();
      expect(find.byType(PostUpdateChangelogDialog), findsNothing);
      expect(AppSettings.instance.lastSeenAppVersion, 'v1.0.7+2022');
      expect(
        memoryPrefs[AppSettings.keyLastSeenAppVersion],
        'v1.0.7+2022',
      );

      // 2) 同版本二次启动：不再自动弹出
      await pumpGate(const ValueKey('launch-2'));
      expect(find.byType(PostUpdateChangelogDialog), findsNothing);

      // 3) 再次升级到新版本 v1.0.8+2023：再次自动弹出一次
      currentVersion = 'v1.0.8+2023';
      await pumpGate(const ValueKey('launch-3'));
      expect(find.byType(PostUpdateChangelogDialog), findsOneWidget);
      expect(find.text('当前版本 v1.0.8+2023'), findsOneWidget);
      await tester.tap(find.text('我知道了'));
      await tester.pumpAndSettle();
      expect(AppSettings.instance.lastSeenAppVersion, 'v1.0.8+2023');
    });

    testWidgets('未同意用户协议时不弹出更新日志，避免双重弹窗重叠', (tester) async {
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
            versionLoader: () async => 'v1.0.7+2022',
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
