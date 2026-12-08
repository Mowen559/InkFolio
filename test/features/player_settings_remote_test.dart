import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/core/player/m3u8_quality_service.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focusable_card.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_settings_sheets.dart';
import 'package:deepcloud_mobile/presentation/pages/player/tv_settings_models.dart';
import 'package:deepcloud_mobile/presentation/pages/player/tv_settings_panel.dart';

String? get focused => FocusManager.instance.primaryFocus?.debugLabel;
Future<void> press(WidgetTester tester, LogicalKeyboardKey key, [int count = 1]) async {
  for (var i = 0; i < count; i++) {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }
}

void main() {
  setUp(() => DeviceProfile.overrideMode = FormFactorOverride.tv);
  tearDown(() => DeviceProfile.overrideMode = FormFactorOverride.auto);
  testWidgets('播放器五类设置、选择子层、步进与原位返回', (tester) async {
    final opener = FocusNode(debugLabel: 'opener'), memory = TvSettingsMemory();
    addTearDown(opener.dispose);
    var speed = 1.0, toggleCount = 0, intro = 0;
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => Scaffold(
                body: TvFocusable(
                    focusNode: opener,
                    autoFocus: true,
                    onTap: () => PlayerSettingsSheets.showPlayerMoreSettings(
                        context: context,
                        m3u8Tracks: [],
                        currentTrack: null,
                        playbackRate: speed,
                        fitMode: BoxFit.contain,
                        systemPipSupported: false,
                        tvMemory: memory,
                        danmakuEnabled: true,
                        onToggleDanmaku: () => toggleCount++,
                        onOpenDownload: () {},
                        onSelectTrack: (_) {},
                        onSelectPlaybackRate: (v) => speed = v,
                        onSelectFitMode: (_) {},
                        onOpenDanmakuSettings: () {},
                        onEnterInAppPip: () {},
                        onEnterSystemPip: () {},
                        onSkipRuleChanged: (rule) => intro = rule?.introSeconds ?? 0),
                    child: const Text('设置'))))));
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.enter);
    expect(focused, 'settings-category-0');
    await press(tester, LogicalKeyboardKey.arrowUp, 20);
    expect(focused, 'settings-category-0');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focused, 'setting-speed');
    await press(tester, LogicalKeyboardKey.enter);
    expect(focused, 'choice-2');
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.escape);
    expect(focused, 'setting-speed');
    expect(speed, 1);
    await press(tester, LogicalKeyboardKey.enter);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.enter);
    expect(speed, 1.25);
    expect(focused, 'setting-speed');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused, 'setting-fit');
    await press(tester, LogicalKeyboardKey.arrowDown, 5);
    expect(focused, 'setting-fit', reason: '禁用清晰度应跳过，底部不循环');
    await press(tester, LogicalKeyboardKey.arrowLeft);
    await press(tester, LogicalKeyboardKey.arrowDown, 2);
    expect(focused, 'settings-category-2');
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.enter);
    expect(toggleCount, 1);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(toggleCount, 2);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    await press(tester, LogicalKeyboardKey.arrowDown, 2);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focused, 'setting-intro');
    await press(tester, LogicalKeyboardKey.arrowRight, 3);
    expect(intro, 15);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused, 'setting-outro');
    await press(tester, LogicalKeyboardKey.escape);
    expect(focused, 'opener');
    await press(tester, LogicalKeyboardKey.enter);
    expect(focused, 'setting-outro');
    await press(tester, LogicalKeyboardKey.escape);
    expect(find.byType(TvSettingsPanel), findsNothing);
  });
  testWidgets('设置长列表定位当前项、失败不提交、返回仅关闭当前层', (tester) async {
    var value = 70;
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => Scaffold(
                body: TvFocusable(
                    autoFocus: true,
                    onTap: () =>
                        showTvSettings(context, title: '长选项', focusSelected: true, closeOnActivate: true, groups: [
                          TvSettingGroup('选项', [
                            for (var i = 0; i < 100; i++)
                              TvSettingEntry(
                                  id: 'item-$i',
                                  title: '选项 $i',
                                  isSelected: () => i == value,
                                  onActivate: () {
                                    if (i == 71) throw StateError('模拟切换失败');
                                    value = i;
                                  }),
                          ])
                        ]),
                    child: const Text('打开'))))));
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.enter);
    expect(focused, 'item-70');
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.enter);
    expect(value, 70);
    expect(focused, 'item-71');
    expect(find.text('未能应用设置，请重试'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.enter);
    expect(value, 72);
    expect(find.byType(TvSettingsPanel), findsNothing);
  });
  testWidgets('弹幕滑杆限幅、开关禁用与上下离行', (tester) async {
    var size = 20.0, opacity = .8;
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => Scaffold(
                body: TvFocusable(
                    autoFocus: true,
                    onTap: () => PlayerSettingsSheets.showDanmakuSettings(
                        context: context,
                        danmakuEnabled: true,
                        fontSize: size,
                        opacity: opacity,
                        onEnabledChanged: (_) {},
                        onFontSizeChanged: (v) => size = v,
                        onOpacityChanged: (v) => opacity = v),
                    child: const Text('弹幕'))))));
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.enter);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focused, 'danmaku-enabled');
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowRight, 10);
    expect(size, 24);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused, 'danmaku-opacity');
    await press(tester, LogicalKeyboardKey.arrowLeft, 20);
    expect(opacity, .2);
    await press(tester, LogicalKeyboardKey.escape);
    expect(find.byType(TvSettingsPanel), findsNothing);
  });
  testWidgets('旧播放会话的设置不能再派发调节命令', (tester) async {
    var valid = true, commands = 0;
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => Scaffold(
                body: TvFocusable(
                    autoFocus: true,
                    onTap: () => showTvSettings(context, title: '会话设置', canApply: () => valid, groups: [
                          TvSettingGroup('播放', [
                            TvSettingEntry(id: 'guarded-step', title: '同步', onStep: (_) => commands++),
                          ])
                        ]),
                    child: const Text('打开'))))));
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.enter);
    await press(tester, LogicalKeyboardKey.arrowRight);
    valid = false;
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(commands, 0);
    expect(focused, 'guarded-step');
    expect(find.text('播放内容已切换，请重新打开设置'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.escape);
    expect(find.byType(TvSettingsPanel), findsNothing);
  });
  for (final size in [const Size(1280, 720), const Size(1920, 1080), const Size(3840, 2160)]) {
    testWidgets('设置在 ${size.width}×${size.height}、文字放大与减少动态效果下无溢出', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(() => {tester.view.resetPhysicalSize(), tester.view.resetDevicePixelRatio()});
      await tester.pumpWidget(MaterialApp(
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2), disableAnimations: true),
              child: child!),
          home: Builder(
              builder: (context) => Scaffold(
                  body: TvFocusable(
                      autoFocus: true,
                      onTap: () => showTvSettings(context, title: '播放设置', groups: [
                            for (final title in ['播放', '声音与字幕', '弹幕', '画面', '更多'])
                              TvSettingGroup(title, [
                                TvSettingEntry(
                                    id: '$title-option',
                                    title: '可调节的播放器设置',
                                    value: () => '100%',
                                    hint: '左右调节，上下切换项目',
                                    onStep: (_) {}),
                              ])
                          ]),
                      child: const Text('打开'))))));
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.enter);
      expect(tester.takeException(), isNull);
      await press(tester, LogicalKeyboardKey.arrowRight);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(tester.takeException(), isNull);
      await press(tester, LogicalKeyboardKey.escape);
      expect(find.byType(TvSettingsPanel), findsNothing);
    });
  }
  testWidgets('真实清晰度选择按 URL 定位当前项，异步切换失败不提交', (tester) async {
    const tracks = [
      M3u8Track(label: '1080P', url: 'https://example.com/a.m3u8', bandwidth: 4000000),
      M3u8Track(label: '720P', url: 'https://example.com/b.m3u8', bandwidth: 2000000)
    ];
    var attempts = 0;
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => Scaffold(
                body: TvFocusable(
                    autoFocus: true,
                    onTap: () => PlayerSettingsSheets.showPlayerMoreSettings(
                        context: context,
                        m3u8Tracks: tracks,
                        currentTrack: const M3u8Track(label: '1080P', url: 'https://example.com/a.m3u8', bandwidth: 1),
                        playbackRate: 1,
                        fitMode: BoxFit.contain,
                        systemPipSupported: false,
                        onOpenDownload: () {},
                        onSelectTrack: (_) => fail('必须等待异步切轨结果'),
                        onSelectTrackAsync: (_) async {
                          attempts++;
                          throw StateError('failed');
                        },
                        onSelectPlaybackRate: (_) {},
                        onSelectFitMode: (_) {},
                        onOpenDanmakuSettings: () {},
                        onEnterInAppPip: () {},
                        onEnterSystemPip: () {}),
                    child: const Text('打开'))))));
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.enter);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.arrowDown, 2);
    expect(focused, 'setting-quality');
    await press(tester, LogicalKeyboardKey.enter);
    expect(focused, 'choice-0');
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.enter);
    expect(attempts, 1);
    expect(find.text('未能应用设置，请重试'), findsOneWidget);
    expect(focused, 'choice-1');
    await press(tester, LogicalKeyboardKey.escape);
    expect(focused, 'setting-quality');
    await press(tester, LogicalKeyboardKey.enter);
    expect(focused, 'choice-0');
    await press(tester, LogicalKeyboardKey.escape);
    await press(tester, LogicalKeyboardKey.escape);
  });
}
