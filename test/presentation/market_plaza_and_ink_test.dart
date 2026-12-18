import 'dart:convert';
import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/core/market/community_plaza_service.dart';
import 'package:deepcloud_mobile/core/market/ink_wallet_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_accordion_sidebar.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_sidebar_profile_entry.dart';
import 'package:deepcloud_mobile/presentation/pages/market/market_plaza_card.dart';
import 'package:deepcloud_mobile/presentation/pages/market/market_plaza_tab_view.dart';
import 'package:deepcloud_mobile/presentation/pages/market/plaza_publish_dialog.dart';
import 'package:deepcloud_mobile/presentation/pages/market/plaza_rule_detail_sheet.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/rule_single_share_sheet.dart';
import 'package:deepcloud_mobile/presentation/pages/rules_manager_page.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/ink_wallet_checkin_card.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Ink & Plaza Models', () {
    test('InkSummary 与 InkCheckinResult 正确解析每日 +5 墨水签到数据', () {
      final summary = InkSummary.fromJson({
        'balance': 12,
        'totalEarned': 20,
        'totalSpent': 8,
        'totalBurned': 3,
        'checkedInToday': true,
        'checkinRewardAmount': 5,
        'todayDate': '2026-12-14',
      });
      expect(summary.balance, 12);
      expect(summary.totalEarned, 20);
      expect(summary.checkedInToday, isTrue);
      expect(summary.checkinRewardAmount, 5);

      final checkin = InkCheckinResult.fromJson({
        'justCheckedIn': true,
        'checkedInToday': true,
        'rewardAmount': 5,
        'balance': 17,
        'checkinDate': '2026-12-14',
      });
      expect(checkin.justCheckedIn, isTrue);
      expect(checkin.balance, 17);
      expect(checkin.rewardAmount, 5);
    });

    test('PlazaRuleCard 定价为 0 时前端解析总消耗仍至少为 1 墨水且正确映射 30 天未更新告警', () {
      final card = PlazaRuleCard.fromJson({
        'id': 1001,
        'ownerUserId': 88,
        'ownerUsername': 'alice',
        'visibility': 'PUBLIC',
        'fileType': 'SHORT_TOKEN',
        'category': 'video',
        'title': '聚阅测试规则',
        'summary': '轻量短口令分享',
        'activeShareCode': 'ABCD1234',
        'shareUri': 'dccloud://ABCD1234',
        'authorPrice': 0,
        'totalInkCost': 0,
        'downloadCount': 9,
        'likeCount': 4,
        'commentCount': 2,
        'followerCount': 12,
        'likedByMe': false,
        'followedByMe': false,
        'unlockedByMe': false,
        'staleWarning': true,
        'staleDays': 35,
      });

      expect(card.authorPrice, 0);
      expect(card.totalInkCost, 1);
      expect(card.staleWarning, isTrue);
      expect(card.staleDays, 35);
      expect(card.followerCount, 12);
    });
  });

  group('Plaza & Ink Widgets', () {
    testWidgets('PlazaRuleDetailSheet 展示 1 墨水导入与 30 天失效告警，且严禁出现免费字样', (tester) async {
      const card = PlazaRuleCard(
        id: 1002,
        ownerUserId: 99,
        ownerUsername: 'bob',
        visibility: 'PUBLIC',
        fileType: 'SHORT_TOKEN',
        category: 'tool',
        title: '短口令工具箱',
        summary: '验证最低 1 墨水计费与 30 天提醒',
        activeShareCode: 'CODE9999',
        shareUri: 'dccloud://CODE9999',
        authorPrice: 0,
        totalInkCost: 1,
        downloadCount: 5,
        likeCount: 3,
        commentCount: 0,
        followerCount: 7,
        likedByMe: false,
        followedByMe: false,
        unlockedByMe: false,
        staleWarning: true,
        staleDays: 33,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlazaRuleDetailSheet(card: card, onChanged: () {}),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('1 墨水导入'), findsOneWidget);
      expect(find.textContaining('超过 33 天未更新'), findsOneWidget);
      expect(find.text('+ 关注作者'), findsOneWidget);
      expect(find.textContaining('免费'), findsNothing);
    });

    testWidgets('PlazaPublishDialog 作者定价 0 时显示总计 1 墨水，严禁出现免费字样', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: PlazaPublishDialog(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('1 墨水'), findsWidgets);
      expect(find.textContaining('私密备份'), findsNothing);
      expect(find.textContaining('不占用个人云空间'), findsOneWidget);
      expect(find.textContaining('免费'), findsNothing);
    });

    testWidgets('MarketPlazaTabView 在 200px 窄栏宽度下正常渲染且无溢出报错', (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 200,
              height: 680,
              child: MarketPlazaTabView(embedded: true),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(tester.takeException(), isNull);
      expect(find.text('传口令 +1墨水'), findsOneWidget);
      expect(find.text('仅看关注'), findsOneWidget);
      expect(find.textContaining('免费'), findsNothing);
    });

    testWidgets('InkWalletCheckinCard 在未登录态默认零态下稳健渲染', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: EdgeInsets.all(16),
              child: InkWalletCheckinCard(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('云通行证墨水'), findsOneWidget);
      expect(find.text('收支明细'), findsOneWidget);
    });

    testWidgets('侧边栏独立「规则分享」入口可切入分享视图，且我的/别人分享卡片均可展示并导入', (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 760));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final rule = HikerRule(id: 'r1', title: '测试影视', group: '影视', author: 'admin', url: 'hiker://empty');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HikerAccordionSidebar(
              rules: [rule],
              currentRule: rule,
              onSelectRule: (_) {},
              onRefreshRules: () {},
              onOpenImport: () {},
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byKey(const ValueKey('sidebar_nav_share')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('sidebar_nav_share')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('全部公开'), findsOneWidget);
      expect(find.text('我的分享'), findsOneWidget);
      expect(find.text('别人的分享'), findsOneWidget);
      expect(find.textContaining('免费'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 300));
    });

    testWidgets('MarketPlazaCard 区分我的分享（私密/公开）与别人的分享且提供导入入口', (tester) async {
      const myPublic = PlazaRuleCard(
        id: 201,
        ownerUserId: 1,
        ownerUsername: 'alice',
        visibility: 'PUBLIC',
        fileType: 'SHORT_TOKEN',
        category: 'tool',
        title: '我的公开工具',
        summary: '',
        activeShareCode: 'MY001122',
        shareUri: 'dccloud://MY001122',
        authorPrice: 0,
        totalInkCost: 1,
        downloadCount: 2,
        likeCount: 0,
        commentCount: 0,
        followerCount: 0,
        likedByMe: false,
        followedByMe: false,
        unlockedByMe: true,
        staleWarning: false,
        staleDays: 0,
      );
      const otherPublic = PlazaRuleCard(
        id: 202,
        ownerUserId: 2,
        ownerUsername: 'bob',
        visibility: 'PUBLIC',
        fileType: 'SHORT_TOKEN',
        category: 'video',
        title: '别人公开的影视',
        summary: '',
        activeShareCode: 'OT001122',
        shareUri: 'dccloud://OT001122',
        authorPrice: 1,
        totalInkCost: 2,
        downloadCount: 10,
        likeCount: 5,
        commentCount: 1,
        followerCount: 4,
        likedByMe: false,
        followedByMe: false,
        unlockedByMe: false,
        staleWarning: false,
        staleDays: 0,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                MarketPlazaCard(card: myPublic, isMine: true, importing: false, onTapCard: () {}, onQuickImport: () {}),
                MarketPlazaCard(card: otherPublic, isMine: false, importing: false, onTapCard: () {}, onQuickImport: () {}),
              ],
            ),
          ),
        ),
      );

      expect(find.text('我的分享'), findsOneWidget);
      expect(find.text('本人导入'), findsOneWidget);
      expect(find.text('2 墨水'), findsOneWidget);
      expect(find.text('2 墨水导入'), findsOneWidget);
      expect(find.textContaining('免费'), findsNothing);
    });

    testWidgets('RulesManagerPage 顶部与嵌入顶栏不再展示「分享到仓库」入口且窄屏无溢出', (tester) async {
      await tester.binding.setSurfaceSize(const Size(600, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final sampleRule = HikerRule(
        id: 'r_top',
        title: '待分享小程序',
        group: '工具',
        author: 'alice',
        version: '1.0',
        url: 'https://example.com',
        sourceJson: '{"title":"待分享小程序"}',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: RulesManagerPage(initialRules: [sampleRule]),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('manage_share_to_repo_btn')), findsNothing);
      expect(find.text('分享到仓库'), findsNothing);
      expect(find.text('分享仓库'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('RuleSingleShareSheet 已移除「分享到仓库 / 提交到社区规则仓库供订阅使用」入口', (tester) async {
      final sampleRule = HikerRule(
        id: 'r_sheet',
        title: '单卡待分享小程序',
        group: '工具',
        author: 'alice',
        version: '1.0',
        url: 'https://example.com',
        sourceJson: '{"title":"单卡待分享小程序"}',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: ElevatedButton(
                  onPressed: () => RuleSingleShareSheet.show(
                    context: ctx,
                    rule: sampleRule,
                    onCopyCloudShortCommand: () {},
                  ),
                  child: const Text('open_sheet'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open_sheet'));
      await tester.pumpAndSettle();

      expect(find.text('分享到仓库'), findsNothing);
      expect(find.text('提交到社区规则仓库供订阅使用'), findsNothing);
      expect(find.text('上传至规则云空间 (dccloud://)'), findsOneWidget);
    });

    testWidgets('P0/P1 修复回归：DeepApp 选规不触发云盘上传，本人详情显示更新/续期与删除按钮', (tester) async {
      final deepApp = HikerRule(
        id: 'deep_1',
        title: '原生应用',
        group: '影视',
        author: 'admin',
        type: 'deep_app',
        url: 'deepapp://demo.box',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: PlazaPublishDialog(initialRule: deepApp)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('原生 DeepApp 不支持发布到规则广场'), findsOneWidget);

      const myStale = PlazaRuleCard(
        id: 301,
        ownerUserId: 1,
        ownerUsername: 'alice',
        visibility: 'PUBLIC',
        fileType: 'SHORT_TOKEN',
        category: 'tool',
        title: '我的超期分享',
        summary: '',
        activeShareCode: 'STALE301',
        shareUri: 'dccloud://STALE301',
        authorPrice: 0,
        totalInkCost: 1,
        downloadCount: 1,
        likeCount: 0,
        commentCount: 0,
        followerCount: 0,
        likedByMe: false,
        followedByMe: false,
        unlockedByMe: true,
        ownedByMe: true,
        staleWarning: true,
        staleDays: 32,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: PlazaRuleDetailSheet(card: myStale, onChanged: () {})),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('更新/续期'), findsOneWidget);
      expect(find.text('删除'), findsOneWidget);
      expect(find.text('本人导入'), findsOneWidget);
      expect(find.text('复制分享码'), findsNothing);
    });

    testWidgets('RulesManagerPage 在 375x800 手机窄屏不显示「分享仓库」且无溢出', (tester) async {
      tester.view.physicalSize = const Size(375, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final normalRule = HikerRule(id: 'r_m', title: '窄屏测试', group: '工具', author: 'a', url: 'https://x.cn');
      await tester.pumpWidget(
        MaterialApp(
          home: RulesManagerPage(initialRules: [normalRule]),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('分享仓库'), findsNothing);
      expect(find.text('分享到仓库'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    test('CommunityPlazaService.fetchComments 兼容后端 PageResult.list 字段解析评论列表', () async {
      final auth = CloudAuthService.instance;
      String b64(Object obj) => base64Url.encode(utf8.encode(jsonEncode(obj))).replaceAll('=', '');
      final exp = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
      auth.setSessionForTesting(
        token: '${b64({'alg': 'RS256'})}.${b64({'sub': '1', 'userName': 'admin', 'exp': exp})}.sig',
        loggedIn: true,
        userId: '1',
        username: 'admin',
      );
      auth.dioForTesting = Dio()
        ..interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
          handler.resolve(Response(
            requestOptions: options,
            statusCode: 200,
            data: {
              'code': '200',
              'data': {
                'list': [
                  {
                    'id': 1,
                    'authorUserId': 1,
                    'authorUsername': 'admin',
                    'content': '还行',
                    'likeCount': 0,
                    'replyCount': 0,
                  }
                ],
                'nextCursorId': '1',
                'total': null,
              },
            },
          ));
        }));
      addTearDown(() => auth.dioForTesting = Dio());

      final items = await CommunityPlazaService.instance.fetchComments(22);
      expect(items, hasLength(1));
      expect(items.first.id, 1);
      expect(items.first.authorUsername, 'admin');
      expect(items.first.content, '还行');
    });

    testWidgets('HikerAccordionSidebar 顶部用户卡片下方展示紧凑签到入口并支持一键签到', (tester) async {
      await tester.binding.setSurfaceSize(const Size(375, 812));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final auth = CloudAuthService.instance;
      String b64(Object obj) => base64Url.encode(utf8.encode(jsonEncode(obj))).replaceAll('=', '');
      final exp = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
      auth.setSessionForTesting(
        token: '${b64({'alg': 'RS256'})}.${b64({'sub': '1', 'userName': 'admin', 'exp': exp})}.sig',
        loggedIn: true,
        userId: '1',
        username: 'admin',
      );
      InkWalletService.instance.clearCache();

      var checkinCalled = false;
      auth.dioForTesting = Dio()
        ..interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
          if (options.path.endsWith('/api/v1/iam/ink/me')) {
            handler.resolve(Response(
              requestOptions: options,
              statusCode: 200,
              data: {
                'code': '200',
                'data': {'balance': 10, 'checkedInToday': false, 'checkinRewardAmount': 5},
              },
            ));
            return;
          }
          if (options.path.endsWith('/api/v1/iam/ink/check-in')) {
            checkinCalled = true;
            handler.resolve(Response(
              requestOptions: options,
              statusCode: 200,
              data: {
                'code': '200',
                'data': {'justCheckedIn': true, 'checkedInToday': true, 'rewardAmount': 5, 'balance': 15},
              },
            ));
            return;
          }
          handler.resolve(Response(requestOptions: options, statusCode: 200, data: {'code': '200', 'data': {}}));
        }));

      addTearDown(() {
        auth.dioForTesting = Dio();
        auth.setSessionForTesting(token: '', loggedIn: false, userId: '', username: '');
        InkWalletService.instance.clearCache();
      });

      final rule = HikerRule(id: 'r1', title: '测试规则', group: '影视', author: 'admin', url: 'hiker://empty');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 330,
              height: 760,
              child: HikerAccordionSidebar(
                rules: [rule],
                currentRule: rule,
                onSelectRule: (_) {},
                onRefreshRules: () {},
                onOpenImport: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final profileRect = tester.getRect(find.byType(HikerSidebarProfileEntry));
      final checkinRect = tester.getRect(find.byKey(const ValueKey('sidebar_checkin_btn')));
      final historyNavRect = tester.getRect(find.byKey(const ValueKey('sidebar_nav_history')));
      final appsNavRect = tester.getRect(find.byKey(const ValueKey('sidebar_nav_apps')));
      expect(checkinRect.top, greaterThanOrEqualTo(profileRect.bottom - 1));
      expect(checkinRect.bottom, lessThanOrEqualTo(historyNavRect.top + 1));
      expect(historyNavRect.bottom, lessThanOrEqualTo(appsNavRect.top + 1));
      expect(find.text('签到 · 10'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('sidebar_checkin_btn')));
      await tester.pumpAndSettle();
      expect(checkinCalled, isTrue);
      expect(find.text('已签到 · 15'), findsOneWidget);
    });
  });
}
