import 'package:flutter/material.dart';
import 'package:flutter_spinkit/flutter_spinkit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/page_frame.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_portal_view.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_state_views.dart';

void main() {
  final sampleRule = HikerRule(
    id: 'test_rule_ux',
    title: '测试规则',
    url: 'https://example.com',
    findRule: 'js:setResult([]);',
  );

  Widget wrapHomePortal({
    required bool globalLoading,
    required List<PageFrame> pageStack,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: HomePortalView(
          isLoading: globalLoading,
          isRefreshing: false,
          isLoadingMore: false,
          errorMessage: null,
          pageStack: pageStack,
          currentRule: sampleRule,
          scrollController: ScrollController(),
          homeSearchController: TextEditingController(),
          filterDimensions: const [],
          selectedFilterMap: const {},
          filterOptions: const [],
          selectedFilterValue: '',
          detectedCaptchaUrl: null,
          onRefresh: () async {},
          onRetry: () {},
          onSwitchRule: () {},
          onPopFrame: () {},
          onResetToHome: () {},
          onOpenMinusOne: () {},
          onSearchSubmitted: (_) {},
          onSearchChanged: () {},
          onMultiFilterChanged: (_) {},
          onFilterSelected: (_) {},
          onItemTap: (_) {},
          onPlayMedia: (_) {},
          onItemLongPress: (_) {},
          onVerified: () {},
          onOpenMarket: () {},
          onOpenSettings: () {},
        ),
      ),
    );
  }

  group('详情页无缝加载动画与播放器首帧动效专项测试', () {
    testWidgets('1. 首页点击进入详情栈帧加载中：展示加载动画，绝不闪现「暂无数据」占位页', (tester) async {
      final homeFrame = PageFrame(
        sessionId: 'home_1',
        rule: sampleRule,
        entry: 'home',
        targetUrl: 'https://example.com',
        pageTitle: '测试规则',
      );
      final loadingDetailFrame = PageFrame(
        sessionId: 'detail_1',
        rule: sampleRule,
        entry: 'detail',
        targetUrl: 'https://example.com/movie/1',
        pageTitle: '科幻大片',
        items: const [],
        isLoading: true,
      );

      await tester.pumpWidget(
        wrapHomePortal(
          globalLoading: false,
          pageStack: [homeFrame, loadingDetailFrame],
        ),
      );

      expect(find.byType(SpinKitFadingCircle), findsOneWidget);
      expect(find.text('正在加载详情内容与选集...'), findsOneWidget);
      expect(find.text('视界辽阔 · 暂无数据'), findsNothing);
    });

    testWidgets('2. 详情栈帧报错时展示明确错误提示，加载完毕确实无数据时才显示空态', (tester) async {
      final homeFrame = PageFrame(
        sessionId: 'home_1',
        rule: sampleRule,
        entry: 'home',
        targetUrl: 'https://example.com',
        pageTitle: '测试规则',
      );
      final errorFrame = PageFrame(
        sessionId: 'detail_err',
        rule: sampleRule,
        entry: 'detail',
        targetUrl: 'https://example.com/movie/2',
        pageTitle: '异常影片',
        items: const [],
        isLoading: false,
        errorMessage: '目标接口超时',
      );

      await tester.pumpWidget(
        wrapHomePortal(
          globalLoading: false,
          pageStack: [homeFrame, errorFrame],
        ),
      );
      expect(find.textContaining('目标接口超时'), findsOneWidget);
      expect(find.text('视界辽阔 · 暂无数据'), findsNothing);

      final emptyFinishedFrame = errorFrame.copyWith(clearError: true, isLoading: false);
      await tester.pumpWidget(
        wrapHomePortal(
          globalLoading: false,
          pageStack: [homeFrame, emptyFinishedFrame],
        ),
      );
      // 二级详情栈帧彻底语义隔离，绝不呈现根目录小程序市场「视界辽阔 · 暂无数据」
      expect(find.text('暂无选集 · 未获取到数据'), findsOneWidget);
      expect(find.text('视界辽阔 · 暂无数据'), findsNothing);

      // 根目录在无数据且无加载态时，呈现根目录空状态
      await tester.pumpWidget(
        wrapHomePortal(
          globalLoading: false,
          pageStack: [homeFrame.copyWith(items: const [])],
        ),
      );
      expect(find.text('视界辽阔 · 暂无数据'), findsOneWidget);
    });

    testWidgets('3. 播放器首帧渲染前分阶段加载动画文案与 SpinKit 动效验证', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => PlayerStateViews.buildLoadingStage(
                context: ctx,
                title: '星际穿越 - 第01集',
                isResolvingSource: true,
              ),
            ),
          ),
        ),
      );
      expect(find.byType(SpinKitFadingCircle), findsOneWidget);
      expect(find.text('星际穿越 - 第01集'), findsOneWidget);
      expect(find.text('正在加载...'), findsOneWidget);
      expect(find.textContaining('凭据'), findsNothing);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => PlayerStateViews.buildLoadingStage(
                context: ctx,
                title: '星际穿越 - 第01集',
                isResolvingSource: false,
                isBufferingFirstFrame: true,
              ),
            ),
          ),
        ),
      );
      expect(find.byType(SpinKitFadingCircle), findsOneWidget);
      expect(find.text('正在缓冲...'), findsOneWidget);
    });
  });
}
