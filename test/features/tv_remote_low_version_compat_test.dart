import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/core/network/http_client.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focus_navigation.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focusable_card.dart';
import 'package:deepcloud_mobile/presentation/components/tv_remote_input_host.dart';

void main() {
  group('TV 遥控器全链路无焦抢救与未包裹页面兜底测试', () {
    setUp(() => DeviceProfile.overrideMode = FormFactorOverride.tv);
    tearDown(() => DeviceProfile.overrideMode = FormFactorOverride.auto);

    testWidgets('无 autofocus 页面在 TV 方向键下自动抢救落焦到首个 TvFocusable', (tester) async {
      final first = FocusNode(debugLabel: 'first-card');
      final second = FocusNode(debugLabel: 'second-card');
      addTearDown(() {
        first.dispose();
        second.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          builder: (ctx, child) => TvRemoteInputHost(child: child!),
          home: Scaffold(
            body: Row(
              children: [
                TvFocusable(
                  focusNode: first,
                  onTap: () {},
                  child: const SizedBox(width: 120, height: 60, child: Text('卡片一')),
                ),
                const SizedBox(width: 24),
                TvFocusable(
                  focusNode: second,
                  onTap: () {},
                  child: const SizedBox(width: 120, height: 60, child: Text('卡片二')),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 初始无焦点（或落在 FocusScopeNode），按右键自动抢救落焦到 first
      expect(first.hasPrimaryFocus, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(first.hasPrimaryFocus, isTrue);

      // 未包裹 TvNavigationScope 的普通子页面，按右键仍可平滑移动到 second
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(second.hasPrimaryFocus, isTrue);
    });

    testWidgets('TvNavigationScope 在焦点落在 FocusScopeNode 时自动定位首个真实节点', (tester) async {
      final scope = FocusScopeNode(debugLabel: 'empty-scope');
      final target = FocusNode(debugLabel: 'real-node');
      addTearDown(() {
        scope.dispose();
        target.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TvNavigationScope(
              scopeNode: scope,
              child: Center(
                child: TvFocusable(
                  focusNode: target,
                  onTap: () {},
                  child: const SizedBox(width: 160, height: 60, child: Text('真实按钮')),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      scope.requestFocus();
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, scope);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(target.hasPrimaryFocus, isTrue);
    });
  });

  group('iOS 14.0 与 Android API 21 低版本兼容契约自检', () {
    test('工程配置满足 iOS 14.0 与 Android minSdk 21 兼容基线', () {
      final podfile = File('ios/Podfile').readAsStringSync();
      expect(podfile, contains("platform :ios, '14.0'"));
      expect(podfile, contains("Gem::Version.new('14.0')"));
      expect(podfile, isNot(contains("= '13.0'")));

      final pbxproj = File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync();
      expect(pbxproj, contains('IPHONEOS_DEPLOYMENT_TARGET = 14.0;'));
      expect(pbxproj, isNot(contains('IPHONEOS_DEPLOYMENT_TARGET = 15.5;')));

      final intents = File('ios/Runner/DeepCloudAppIntents.swift').readAsStringSync();
      expect(intents, contains('if #available(iOS 14.0, *)'));
      expect(intents, contains('itemContentType: "public.content"'));

      final gradle = File('android/app/build.gradle').readAsStringSync();
      expect(gradle, contains('minSdk = isTvBuild ? 23 : 21'));

      final mediaStore = File(
        'android/app/src/main/kotlin/com/deepcloud/app/deepcloud_mobile/AndroidMediaStoreBridge.kt',
      ).readAsStringSync();
      expect(mediaStore, contains('ContextCompat.checkSelfPermission'));
      expect(mediaStore, contains('ActivityCompat.requestPermissions'));

      final mainAct = File(
        'android/app/src/main/kotlin/com/deepcloud/app/deepcloud_mobile/MainActivity.kt',
      ).readAsStringSync();
      expect(mainAct, contains('"sdkInt" to Build.VERSION.SDK_INT'));

      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('mobile_scanner: ^5.2.3'));
    });

    test('AppHttpClient.configureAndroidSdk(21) 在低版本 Android 下不崩溃', () {
      AppHttpClient.configureAndroidSdk(21);
      expect(AppHttpClient.instance.dio, isNotNull);
      expect(AppHttpClient.instance.directDio, isNotNull);
    });
  });
}
