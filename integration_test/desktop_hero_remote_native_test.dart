import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_banner_carousel.dart';
import 'package:deepcloud_mobile/presentation/components/immersive_hero_layout.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focusable_card.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focus_navigation.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_settings_sheets.dart';
import 'package:deepcloud_mobile/presentation/pages/player/tv_settings_panel.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
      'Windows desktop hero and remote settings preserve desktop profile',
      (t) async {
    expect(Platform.isWindows, true);
    DeviceProfile.overrideMode = FormFactorOverride.auto;
    await t.binding.setSurfaceSize(const Size(1280, 720));
    final output = Directory(
        Platform.environment['DEEPCLOUD_HERO_EVIDENCE_DIR'] ??
            '${Directory.systemTemp.path}/deepcloud-hero-remote');
    await output.create(recursive: true);
    final capture = GlobalKey(),
        play = FocusNode(debugLabel: 'play'),
        top = FocusNode(debugLabel: 'toolbar');
    final slides = List.generate(
        5, (i) => RuleItem(title: '中立海报 ${i + 1}', desc: '遥控器交互验证 · 示例内容'));
    var activated = 0;
    Future<void> shot(String name) async {
      final boundary =
          capture.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      await File('${output.path}/$name.png')
          .writeAsBytes(data!.buffer.asUint8List());
    }

    await t.pumpWidget(RepaintBoundary(
        key: capture,
        child: MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
                body: TvNavigationScope(
                    child: Stack(children: [
              Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: 650,
                  child: HikerBannerCarousel(
                      item: slides.first,
                      customSlides: slides,
                      height: 650,
                      immersiveMode: true,
                      topSafePadding: 56,
                      focusNode: play,
                      overlayNavItems: const [
                        ImmersiveNavItem(label: '首页', isSelected: true),
                        ImmersiveNavItem(label: '日漫', isSelected: false),
                        ImmersiveNavItem(label: '国漫', isSelected: false)
                      ],
                      onOverlayNavTap: (_) {},
                      onItemClick: (_) => activated++)),
              Positioned(
                  top: 8,
                  right: 20,
                  child: TvFocusable(
                      focusNode: top,
                      onTap: () {},
                      child: const Padding(
                          padding: EdgeInsets.all(12),
                          child: Text('主页    最近    设置')))),
            ]))))));
    await t.pumpAndSettle();
    top.requestFocus();
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pumpAndSettle();
    expect(play.hasPrimaryFocus, true);
    await shot('desktop-play-focus');
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pumpAndSettle();
    expect(
        FocusManager.instance.primaryFocus?.debugLabel, 'desktop-hero-thumb-1');
    await shot('desktop-thumbnail-focus');
    expect(activated, 0);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    await t.pumpWidget(RepaintBoundary(
        key: capture,
        child: MaterialApp(
            home: Builder(
                builder: (context) => Scaffold(
                    body: TvFocusable(
                        autoFocus: true,
                        child: const Text('遥控打开视频设置'),
                        onTap: () =>
                            PlayerSettingsSheets.showPlayerMoreSettings(
                                context: context,
                                m3u8Tracks: [],
                                currentTrack: null,
                                playbackRate: 1,
                                fitMode: BoxFit.contain,
                                systemPipSupported: false,
                                onOpenDownload: () {},
                                onSelectTrack: (_) {},
                                onSelectPlaybackRate: (_) {},
                                onSelectFitMode: (_) {},
                                onOpenDanmakuSettings: () {},
                                onEnterInAppPip: () {},
                                onEnterSystemPip: () {})))))));
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(find.byType(TvSettingsPanel), findsOneWidget);
    expect(DeviceProfile.overrideMode, FormFactorOverride.auto);
    await shot('desktop-remote-settings');
    await File('${output.path}/evidence.json').writeAsString(jsonEncode({
      'platform': 'windows',
      'renderer': 'actual Flutter Windows',
      'profileOverride': 'auto',
      'viewport': [1280, 720],
      'data': 'neutral-fixture',
      'mediaDecodeVerified': false,
      'physicalRemoteVerified': false,
      'cases': [
        'toolbar-to-play',
        'independent-thumbnail-focus',
        'desktop-remote-settings'
      ],
      'formalRuleWrites': 0
    }));
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    play.dispose();
    top.dispose();
  }, timeout: const Timeout(Duration(minutes: 5)));
}
