import 'dart:convert';
import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/core/config/community_support_links.dart';
import 'package:deepcloud_mobile/core/guide/feature_guide_anchor_registry.dart';
import 'package:deepcloud_mobile/core/guide/feature_guide_models.dart';
import 'package:deepcloud_mobile/presentation/components/guide/tutorial_guide_sidebar_pane.dart';
import 'package:deepcloud_mobile/presentation/components/guide/tutorial_share_dialog.dart';
import 'package:deepcloud_mobile/presentation/components/guide/tutorial_video_preview_dialog.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_accordion_sidebar.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/contact_us_dialog.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    CloudAuthService.instance.dio.interceptors.clear();
    CommunitySupportLinks.resetForTesting();
    FeatureGuideAnchorRegistry.instance.clearForTest();
  });

  String buildJwt(String userId, String username) {
    final header = base64Url
        .encode(utf8.encode('{"alg":"none","typ":"JWT"}'))
        .replaceAll('=', '');
    final exp =
        DateTime.now().add(const Duration(hours: 2)).millisecondsSinceEpoch ~/
            1000;
    final payload = base64Url
        .encode(utf8.encode(
            jsonEncode({'sub': userId, 'userName': username, 'exp': exp})))
        .replaceAll('=', '');
    return '$header.$payload.sig';
  }

  testWidgets('侧边栏独立展示「教程引导」并移除拥挤问号按钮，离线与在线均可用', (tester) async {
    CloudAuthService.instance.setSessionForTesting(
      token: buildJwt('10', 'tester'),
      userId: '10',
      username: 'tester',
      loggedIn: true,
      offlineGuestMode: false,
    );

    CloudAuthService.instance.dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) {
        if (options.uri.path == '/api/v1/market/tutorials/public') {
          handler.resolve(Response(
            requestOptions: options,
            statusCode: 200,
            data: {
              'code': '200',
              'data': {
                'policy': {
                  'allowUserShare': true,
                  'requireAdminAudit': false,
                  'showBuiltinGuide': true,
                  'showVideoGuides': true
                },
                'records': [],
                'total': 0,
              },
            },
          ));
          return;
        }
        handler.resolve(Response(
            requestOptions: options,
            statusCode: 200,
            data: {'code': '200', 'data': {}}));
      },
    ));

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 720,
          height: 760,
          child: HikerAccordionSidebar(
            rules: const [],
            currentRule: null,
            onSelectRule: (_) {},
            onRefreshRules: () {},
            onOpenImport: () {},
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('sidebar_guide_btn')), findsNothing);
    expect(find.byKey(const ValueKey('sidebar_nav_guide')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('sidebar_nav_guide')));
    await tester.pumpAndSettle();
    expect(find.byType(TutorialGuideSidebarPane), findsOneWidget);
    expect(find.text('软件内交互引导'), findsOneWidget);
    final mcpGuideChip =
        find.byKey(const ValueKey('tutorial_chapter_mcpSetup'));
    expect(mcpGuideChip, findsOneWidget);
    await tester.tap(mcpGuideChip);
    expect(
        FeatureGuideAnchorRegistry.instance.pendingGuideRequest.value?.chapter,
        GuideChapter.mcpSetup);

    // 切换为离线模式后依然保留「教程引导」入口，且隐藏分享按钮
    CloudAuthService.instance.setSessionForTesting(
      loggedIn: false,
      offlineGuestMode: true,
      notify: true,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sidebar_nav_guide')), findsOneWidget);
    expect(find.byKey(const ValueKey('tutorial_share_btn')), findsNothing);
  });

  testWidgets('教程引导支持软件内触发、云端策略显隐、B站视频外链打开与用户 BV 号分享', (tester) async {
    CloudAuthService.instance.setSessionForTesting(
      token: buildJwt('10', 'tester'),
      userId: '10',
      username: 'tester',
      loggedIn: true,
    );

    final sharedBodies = <Map<String, dynamic>>[];
    final launchedUrls = <String>[];
    var closeCount = 0;

    CloudAuthService.instance.dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) {
        final path = options.uri.path;
        if (options.method == 'GET' &&
            path == '/api/v1/market/tutorials/public') {
          handler.resolve(Response(
            requestOptions: options,
            statusCode: 200,
            data: {
              'code': '200',
              'data': {
                'policy': {
                  'allowUserShare': true,
                  'requireAdminAudit': false,
                  'showBuiltinGuide': true,
                  'showVideoGuides': true
                },
                'records': [
                  {
                    'id': 1,
                    'ownerUserId': 1,
                    'ownerUsername': '官方管理员',
                    'official': true,
                    'pinned': true,
                    'status': 'PUBLISHED',
                    'title': 'B站 3 分钟上手导入指南',
                    'category': 'getting_started',
                    'summary': '覆盖规则仓库与口令导入全流程',
                    'videoUrl': 'https://www.bilibili.com/video/BV1xx411c7mD',
                    'platform': 'BILIBILI',
                    'durationText': '03:20',
                    'likeCount': 8,
                    'likedByMe': false,
                    'ownedByMe': false,
                  },
                ],
                'total': 1,
              },
            },
          ));
          return;
        }
        if (options.method == 'POST' &&
            path == '/api/v1/market/tutorials/share') {
          sharedBodies.add(Map<String, dynamic>.from(options.data as Map));
          handler.resolve(Response(
            requestOptions: options,
            statusCode: 200,
            data: {
              'code': '200',
              'data': {
                'id': 2,
                'ownerUserId': 10,
                'ownerUsername': 'tester',
                'official': false,
                'pinned': false,
                'status': 'PUBLISHED',
                'title': '用户分享BV技巧',
                'category': 'import',
                'summary': '',
                'videoUrl': sharedBodies.last['videoUrl'],
                'platform': 'BILIBILI',
                'durationText': '',
                'likeCount': 0,
                'likedByMe': false,
                'ownedByMe': true,
              },
            },
          ));
          return;
        }
        handler.resolve(Response(
            requestOptions: options,
            statusCode: 200,
            data: {'code': '200', 'data': {}}));
      },
    ));

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 480,
          height: 760,
          child: TutorialGuideSidebarPane(
            onCloseSidebar: () => closeCount++,
            embedVideoWebview: false,
            launcherOverride: (uri) async {
              launchedUrls.add(uri.toString());
              return true;
            },
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('B站'), findsOneWidget);
    expect(find.text('官方'), findsWidgets);
    expect(find.text('B站 3 分钟上手导入指南'), findsOneWidget);

    // 点击视频卡片打开预览弹窗，并触发外部打开 B 站链接
    await tester.tap(find.byKey(const ValueKey('tutorial_video_1')));
    await tester.pumpAndSettle();
    expect(find.byType(TutorialVideoPreviewDialog), findsOneWidget);
    await tester.tap(find.text('用 B 站 / 浏览器打开'));
    await tester.pumpAndSettle();
    expect(launchedUrls.last,
        equals('https://www.bilibili.com/video/BV1xx411c7mD'));
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();

    // 用户通过 BV 号投稿分享，自动标准化为完整 B 站链接
    await tester.tap(find.byKey(const ValueKey('tutorial_share_btn')));
    await tester.pumpAndSettle();
    final fields = find.descendant(
        of: find.byType(TutorialShareDialog), matching: find.byType(TextField));
    await tester.enterText(fields.at(0), '用户分享BV技巧');
    await tester.enterText(fields.at(1), 'BV1ab4y1c7XY');
    await tester.tap(find.text('发布分享'));
    await tester.pumpAndSettle();
    expect(sharedBodies.last['videoUrl'],
        equals('https://www.bilibili.com/video/BV1ab4y1c7XY'));

    // 点击软件内交互引导触发全程漫游并收起侧栏
    await tester.tap(find.byKey(const ValueKey('tutorial_builtin_full_btn')));
    await tester.pump();
    expect(closeCount, equals(1));
    expect(FeatureGuideAnchorRegistry.instance.pendingGuideRequest.value,
        isNotNull);
  });

  test('联系我们初始化含默认4条地址，同步云端管理员配置后实时更新列表', () async {
    expect(CommunitySupportLinks.contactLinks.length, equals(4));

    CloudAuthService.instance.dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) {
        if (options.uri.path == '/api/v1/system/public/contact-links') {
          handler.resolve(Response(
            requestOptions: options,
            statusCode: 200,
            data: {
              'code': '200',
              'data': [
                {
                  'linkKey': 'qq_channel',
                  'title': '云端新频道',
                  'badge': '官方群',
                  'description': '云端动态更新的联系地址',
                  'url': 'https://pd.qq.com/s/cloudnew',
                  'iconType': 'qq_channel',
                },
              ],
            },
          ));
          return;
        }
        handler.resolve(Response(
            requestOptions: options,
            statusCode: 200,
            data: {'code': '200', 'data': []}));
      },
    ));

    await CommunitySupportLinks.syncFromCloud(persistCache: false);
    expect(CommunitySupportLinks.contactLinks.length, equals(1));
    expect(CommunitySupportLinks.contactLinks.first.url,
        equals('https://pd.qq.com/s/cloudnew'));
  });

  testWidgets('ContactUsDialog 响应云端联系渠道更新实时渲染', (tester) async {
    CommunitySupportLinks.setContactLinksForTesting(const [
      CommunityLinkItem(
        id: 'qq_channel',
        title: '云端新频道',
        badge: '官方群',
        description: '云端动态更新的联系地址',
        url: 'https://pd.qq.com/s/cloudnew',
        iconType: 'qq_channel',
      ),
    ]);

    await tester
        .pumpWidget(const MaterialApp(home: Scaffold(body: ContactUsDialog())));
    await tester.pumpAndSettle();
    expect(find.text('云端新频道'), findsOneWidget);
    expect(find.text('云端动态更新的联系地址'), findsNothing);
    expect(find.textContaining('https://'), findsNothing);
  });
}
