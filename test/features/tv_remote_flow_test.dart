import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_banner_carousel.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focusable_card.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focus_navigation.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focus_reveal.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_minus_one_drawer.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_settings_sheets.dart';

// 集成真实浏览/抽屉/设置组件与 Navigator；播放画面不启动媒体内核。
class _RemoteFlow extends StatefulWidget {
  const _RemoteFlow({super.key});
  @override
  State<_RemoteFlow> createState() => _RemoteFlowState();
}

class _RemoteFlowState extends State<_RemoteFlow> with SingleTickerProviderStateMixin {
  late final drawer = AnimationController(vsync: this, duration: const Duration(milliseconds: 200));
  final play = FocusNode(debugLabel: 'flow-hero-play');
  final rules =
      List.generate(3, (i) => HikerRule(id: '$i', title: '示例应用 $i', author: '测试', group: '影视', url: 'hiker://empty'));
  final shortcuts = FocusNode(skipTraversal: true);
  int shortcutCommands = 0;
  int selected = 0;
  double speed = 1;
  @override
  void dispose() {
    drawer.dispose();
    play.dispose();
    shortcuts.dispose();
    super.dispose();
  }

  Widget _routeButton(BuildContext context, String title, VoidCallback action) => Scaffold(
      body: TvNavigationScope(
          onBack: () => Navigator.of(context).pop(),
          child: Center(
              child: TvFocusable(
                  autoFocus: true,
                  onTap: action,
                  child: Padding(padding: const EdgeInsets.all(20), child: Text(title))))));
  Widget _playbackButton(BuildContext context, String title, VoidCallback action) => KeyboardListener(
      focusNode: shortcuts,
      onKeyEvent: (event) {
        if (event is KeyDownEvent && TvFocusReveal.direction(event.logicalKey) != null) shortcutCommands++;
      },
      child: _routeButton(context, title, action));
  void _showPlayback(BuildContext context) => Navigator.of(context).push(MaterialPageRoute(
      builder: (ctx) => _playbackButton(
          ctx,
          '播放设置',
          () => PlayerSettingsSheets.showPlayerMoreSettings(
              context: ctx,
              m3u8Tracks: const [],
              currentTrack: null,
              playbackRate: speed,
              fitMode: BoxFit.contain,
              systemPipSupported: false,
              onOpenDownload: () {},
              onSelectTrack: (_) {},
              onSelectPlaybackRate: (v) => speed = v,
              onSelectFitMode: (_) {},
              onOpenDanmakuSettings: () {},
              onEnterInAppPip: () {},
              onEnterSystemPip: () {}))));
  void _showDetail(BuildContext context) => Navigator.of(context)
      .push(MaterialPageRoute(builder: (ctx) => _routeButton(ctx, '播放第一集', () => _showPlayback(ctx))));
  @override
  Widget build(BuildContext context) => Scaffold(
      body: AnimatedBuilder(
          animation: drawer,
          builder: (context, _) => Stack(children: [
                ExcludeFocus(
                    excluding: drawer.value > 0 || drawer.status == AnimationStatus.forward,
                    child: TvNavigationScope(
                        child: Column(children: [
                      TvFocusable(
                          autoFocus: true,
                          onTap: () => drawer.forward(),
                          child: const Padding(padding: EdgeInsets.all(20), child: Text('小程序'))),
                      Expanded(
                          child: SingleChildScrollView(
                              child: HikerBannerCarousel(
                                  item: RuleItem(title: '示例海报'),
                                  focusNode: play,
                                  height: 400,
                                  onItemClick: (_) => _showDetail(context)))),
                    ]))),
                HomeMinusOneDrawer(
                    animation: drawer,
                    controller: drawer,
                    panelWidth: 380,
                    rules: rules,
                    currentRule: rules[selected],
                    onSelectRule: (rule) {
                      setState(() => selected = rules.indexOf(rule));
                      drawer.reverse().then((_) {
                        if (mounted) play.requestFocus();
                      });
                    },
                    onRefreshRules: () {},
                    onOpenImport: () {},
                    onOpenDownloads: () {},
                    onClose: () => drawer.reverse()),
              ])));
}

void main() {
  setUp(() => DeviceProfile.overrideMode = FormFactorOverride.tv);
  tearDown(() => DeviceProfile.overrideMode = FormFactorOverride.auto);
  for (final size in [const Size(1280, 720), const Size(1920, 1080), const Size(3840, 2160)]) {
    testWidgets('${size.width}×${size.height} 遥控选源→海报→详情→播放控件→设置→逐层原位返回', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(() => {tester.view.resetPhysicalSize(), tester.view.resetDevicePixelRatio()});
      final key = GlobalKey<_RemoteFlowState>();
      await tester.pumpWidget(MaterialApp(
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2), disableAnimations: true),
              child: child!),
          home: _RemoteFlow(key: key)));
      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }

      await tester.pumpAndSettle();
      await press(LogicalKeyboardKey.enter);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'sidebar-rule-0');
      await press(LogicalKeyboardKey.arrowDown);
      await press(LogicalKeyboardKey.enter);
      expect(key.currentState!.selected, 1);
      expect(key.currentState!.play.hasPrimaryFocus, true);
      await press(LogicalKeyboardKey.enter);
      expect(find.text('播放第一集'), findsOneWidget);
      await press(LogicalKeyboardKey.enter);
      expect(find.text('播放设置'), findsOneWidget);
      await press(LogicalKeyboardKey.enter);
      await press(LogicalKeyboardKey.arrowRight);
      await press(LogicalKeyboardKey.enter);
      await press(LogicalKeyboardKey.arrowDown);
      await press(LogicalKeyboardKey.enter);
      expect(key.currentState!.speed, 1.25);
      expect(key.currentState!.shortcutCommands, 0);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      await press(LogicalKeyboardKey.escape);
      expect(find.text('播放设置'), findsOneWidget);
      await press(LogicalKeyboardKey.escape);
      expect(find.text('播放第一集'), findsOneWidget);
      await press(LogicalKeyboardKey.escape);
      expect(key.currentState!.play.hasPrimaryFocus, true);
      expect(key.currentState!.drawer.value, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
