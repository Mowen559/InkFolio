import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focus_navigation.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focusable_card.dart';
import 'package:deepcloud_mobile/presentation/components/tv_hero_carousel.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_keyboard_controller.dart';
import 'package:deepcloud_mobile/presentation/pages/player/tv_settings_models.dart';
import 'package:deepcloud_mobile/presentation/pages/player/tv_settings_panel.dart';

void main() {
  setUp(() => DeviceProfile.overrideMode = FormFactorOverride.tv);
  tearDown(() => DeviceProfile.overrideMode = FormFactorOverride.auto);

  test('PlayerKeyboardController 支持长按快进退与调音，且直播流 duration==0 不误 seek', () {
    final seeks = <Duration>[];
    final volumes = <double>[];

    PlayerKeyboardController.handleKeyEvent(
      event: const KeyRepeatEvent(
        physicalKey: PhysicalKeyboardKey.arrowRight,
        logicalKey: LogicalKeyboardKey.arrowRight,
        timeStamp: Duration.zero,
      ),
      showControls: false,
      isPlaying: true,
      position: const Duration(seconds: 20),
      duration: const Duration(minutes: 10),
      currentVolume: 50,
      danmakuEnabled: true,
      isFullscreen: true,
      currentEpIndex: 0,
      totalEpisodes: 1,
      onWakeControls: () {},
      onPlayOrPause: () {},
      onPlay: () {},
      onPause: () {},
      onOpenEpisodeDrawer: () {},
      onSeek: seeks.add,
      onSwitchEpisode: (_) {},
      onVolumeChanged: volumes.add,
      onToggleMute: () {},
      onToggleDanmaku: () {},
      onToggleFullscreen: (_) {},
      onBackAction: () => true,
      onTriggerBack: () {},
      showOsd: (_, __) {},
      startHideTimer: () {},
      cancelHideTimer: () {},
    );
    expect(seeks, [const Duration(seconds: 30)]);

    PlayerKeyboardController.handleKeyEvent(
      event: const KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.arrowRight,
        logicalKey: LogicalKeyboardKey.arrowRight,
        timeStamp: Duration.zero,
      ),
      showControls: false,
      isPlaying: true,
      position: const Duration(seconds: 20),
      duration: Duration.zero,
      currentVolume: 50,
      danmakuEnabled: true,
      isFullscreen: true,
      currentEpIndex: 0,
      totalEpisodes: 1,
      onWakeControls: () {},
      onPlayOrPause: () {},
      onPlay: () {},
      onPause: () {},
      onOpenEpisodeDrawer: () {},
      onSeek: seeks.add,
      onSwitchEpisode: (_) {},
      onVolumeChanged: volumes.add,
      onToggleMute: () {},
      onToggleDanmaku: () {},
      onToggleFullscreen: (_) {},
      onBackAction: () => true,
      onTriggerBack: () {},
      showOsd: (_, __) {},
      startHideTimer: () {},
      cancelHideTimer: () {},
    );
    expect(seeks.length, 1, reason: '直播流 duration==0 时不得触发 seek');

    PlayerKeyboardController.handleKeyEvent(
      event: const KeyRepeatEvent(
        physicalKey: PhysicalKeyboardKey.arrowUp,
        logicalKey: LogicalKeyboardKey.arrowUp,
        timeStamp: Duration.zero,
      ),
      showControls: false,
      isPlaying: true,
      position: Duration.zero,
      duration: Duration.zero,
      currentVolume: 50,
      danmakuEnabled: true,
      isFullscreen: true,
      currentEpIndex: 0,
      totalEpisodes: 1,
      onWakeControls: () {},
      onPlayOrPause: () {},
      onPlay: () {},
      onPause: () {},
      onOpenEpisodeDrawer: () {},
      onSeek: seeks.add,
      onSwitchEpisode: (_) {},
      onVolumeChanged: volumes.add,
      onToggleMute: () {},
      onToggleDanmaku: () {},
      onToggleFullscreen: (_) {},
      onBackAction: () => true,
      onTriggerBack: () {},
      showOsd: (_, __) {},
      startHideTimer: () {},
      cancelHideTimer: () {},
    );
    expect(volumes, [60]);
  });

  testWidgets('TvHeroCarousel 主按钮左键可移出到相邻控件', (tester) async {
    final sidebar = FocusNode(debugLabel: 'sidebar-item');
    final play = FocusNode(debugLabel: 'hero-play-btn');
    addTearDown(() {
      sidebar.dispose();
      play.dispose();
    });
    final slides = [RuleItem(title: '海报 0'), RuleItem(title: '海报 1')];

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: TvNavigationScope(
          child: Row(
            children: [
              SizedBox(
                width: 140,
                height: 460,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 110),
                    child: TvFocusable(
                      focusNode: sidebar,
                      onTap: () {},
                      child: const SizedBox(width: 120, height: 60, child: Text('侧栏')),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: TvHeroCarousel(
                  slides: slides,
                  index: 0,
                  height: 460,
                  focusNode: play,
                  onSelect: (_) {},
                  onActivate: (_) {},
                ),
              ),
            ],
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    play.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(sidebar.hasPrimaryFocus, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('TvNavigationScope 忽略 ExcludeFocus 内部节点', (tester) async {
    final first = FocusNode(debugLabel: 'first');
    final hidden = FocusNode(debugLabel: 'hidden');
    final last = FocusNode(debugLabel: 'last');
    addTearDown(() {
      first.dispose();
      hidden.dispose();
      last.dispose();
    });

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: TvNavigationScope(
          child: Column(
            children: [
              TvFocusable(focusNode: first, onTap: () {}, child: const SizedBox(width: 180, height: 50, child: Text('首项'))),
              ExcludeFocus(
                excluding: true,
                child: TvFocusable(focusNode: hidden, onTap: () {}, child: const SizedBox(width: 180, height: 50, child: Text('屏蔽项'))),
              ),
              const SizedBox(height: 20),
              TvFocusable(focusNode: last, onTap: () {}, child: const SizedBox(width: 180, height: 50, child: Text('末项'))),
            ],
          ),
        ),
      ),
    ));
    first.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(hidden.hasFocus, isFalse);
    expect(last.hasPrimaryFocus, isTrue);
  });

  testWidgets('TvSettingsPanel 空 groups 安全渲染且聚焦关闭按钮不抛 RangeError', (tester) async {
    final memory = TvSettingsMemory();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: TvSettingsPanel(
          title: '播放设置',
          groups: const [],
          memory: memory,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('关闭设置'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
