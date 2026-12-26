import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 播放器跨端屏幕方向中枢与 iOS 容器（如 zContainer）软件横屏兜底辅助器
class PlayerOrientationHelper {
  PlayerOrientationHelper._();

  static const MethodChannel windowChannel = MethodChannel('deepcloud/window');
  static const Duration nativeRequestTimeout = Duration(milliseconds: 450);

  static const List<DeviceOrientation> landscapeOnly = [
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ];

  static const List<DeviceOrientation> mobilePlayerAllowed = [
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
    DeviceOrientation.portraitUp,
  ];

  static List<String> orientationNames(List<DeviceOrientation> orientations) =>
      orientations.map((o) => o.name).toList(growable: false);

  /// 同步请求系统方向并在 iOS 上追加原生 `UIWindowScene.requestGeometryUpdate` 通道调用
  ///
  /// 返回值表示原生通道是否明确报告已完成目标方向旋转（仅 iOS 具备该回执；其他平台返回 `true`）。
  static Future<bool> applyMobileOrientations(
    List<DeviceOrientation> orientations, {
    bool? fullscreen,
    bool? isIosOverride,
    bool? isAndroidOverride,
    MethodChannel? channelOverride,
  }) async {
    final isIos = isIosOverride ?? (!kIsWeb && Platform.isIOS);
    final isAndroid = isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);
    final channel = channelOverride ?? windowChannel;

    try {
      await SystemChrome.setPreferredOrientations(orientations);
    } catch (_) {}

    if (isIos) {
      try {
        final res = await channel.invokeMapMethod<String, dynamic>(
          'setOrientation',
          {
            'orientations': orientationNames(orientations),
            if (fullscreen != null) 'fullscreen': fullscreen,
          },
        ).timeout(nativeRequestTimeout);
        if (res != null && res['rotated'] == true) {
          return true;
        }
        return false;
      } catch (_) {
        return false;
      }
    }

    if (isAndroid && fullscreen != null) {
      try {
        await channel.invokeMethod('setFullscreen', {'fullscreen': fullscreen});
      } catch (_) {}
    }
    return true;
  }

  /// 计算 iOS `PlayerPage.initState` 应当立即请求的方向，避免 `initialFullscreen == true` 先发竖屏竞态
  static List<DeviceOrientation> initialOrientationsFor({
    required bool initialFullscreen,
  }) =>
      initialFullscreen ? landscapeOnly : mobilePlayerAllowed;

  /// 判断是否应启用软件 90° 横屏兜底（仅当 iOS 全屏且原生/容器确实未旋转至横屏时生效）
  static bool shouldUseSoftwareLandscapeFallback({
    required bool isIos,
    required bool isFullscreen,
    required bool embeddedMode,
    required bool inSystemPip,
    required bool nativeRotationBlocked,
    required double viewportWidth,
    required double viewportHeight,
  }) =>
      isIos &&
      isFullscreen &&
      !embeddedMode &&
      !inSystemPip &&
      nativeRotationBlocked &&
      viewportWidth > 0 &&
      viewportHeight > 0 &&
      viewportWidth < viewportHeight;

  /// 顺时针 90° (`quarterTurns: 1`) 旋转时将物理屏幕安全区映射到逻辑子视图边距
  static EdgeInsets rotatePaddingClockwise(EdgeInsets orig) => EdgeInsets.fromLTRB(
        orig.top,
        orig.right,
        orig.bottom,
        orig.left,
      );

  /// 构造顺时针 90° 旋转后的逻辑 `MediaQueryData`
  static MediaQueryData buildRotatedMediaQuery(MediaQueryData orig) => orig.copyWith(
        size: Size(orig.size.height, orig.size.width),
        padding: rotatePaddingClockwise(orig.padding),
        viewPadding: rotatePaddingClockwise(orig.viewPadding),
        viewInsets: rotatePaddingClockwise(orig.viewInsets),
      );

  /// 按需以 `RotatedBox(quarterTurns: 1)` 承载横屏全屏播放器；若视口已物理横屏或退出全屏则原样透传
  static Widget wrapSoftwareLandscapeIfNeeded({
    required BuildContext context,
    required bool active,
    required Widget child,
  }) {
    if (!active) return child;
    final media = MediaQuery.of(context);
    if (media.size.width >= media.size.height) return child;
    return ColoredBox(
      color: Colors.black,
      child: RotatedBox(
        quarterTurns: 1,
        child: MediaQuery(
          data: buildRotatedMediaQuery(media),
          child: child,
        ),
      ),
    );
  }
}
