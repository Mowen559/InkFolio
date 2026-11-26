import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../domain/models/col_type.dart';
import '../database/app_database.dart';

/// 屏幕窗口尺寸级别 (对齐 Material 3 Breakpoints 规范)
enum WindowSizeClass {
  /// 紧凑型窗口 (手机竖屏、折叠屏外屏、平板分屏模式, 宽度 < 600dp)
  compact,

  /// 中等尺寸窗口 (折叠屏展开态、平板竖屏、桌面小窗口, 600dp <= 宽度 < 840dp)
  medium,

  /// 展开型大屏窗口 (平板横屏、桌面全屏、电视大屏, 宽度 >= 840dp)
  expanded,
}

/// 物理设备形态分类
enum DeviceFormFactor {
  /// 智能手机 (触控操作, 单手/双手竖屏为主)
  phone,

  /// 平板电脑 (多点触控, 宽视野大屏, 支持横竖屏旋转)
  tablet,

  /// 电视机与电视盒子 (10-Foot 沉浸体验, D-Pad 遥控器空间寻焦, 无触控)
  tv,

  /// 桌面电脑 (Windows / macOS / Linux, 键盘鼠标精准交互)
  desktop,
}

/// 用户偏好的形态覆盖模式
enum FormFactorOverride {
  auto,
  phone,
  tablet,
  tv,
}

/// 工业级多端设备形态探测与自适应响应式配置中枢 (DeviceProfile)
class DeviceProfile {
  /// 用户手动覆盖模式 (持久化由 AppDatabase 恢复)
  static FormFactorOverride overrideMode = FormFactorOverride.auto;
  static final ValueNotifier<FormFactorOverride> overrideModeNotifier =
      ValueNotifier<FormFactorOverride>(FormFactorOverride.auto);
  static final ValueNotifier<bool> playerFullscreenNotifier = ValueNotifier<bool>(false);

  /// 向下兼容旧属性开关
  static bool get forceTvMode => overrideMode == FormFactorOverride.tv;
  static set forceTvMode(bool val) {
    overrideMode = val ? FormFactorOverride.tv : FormFactorOverride.auto;
    overrideModeNotifier.value = overrideMode;
  }

  /// 初始化并从本地加载用户自定义的形态配置
  static Future<void> init() async {
    final modeStr = await AppDatabase.instance.getVar('sys_device_override_mode');
    if (modeStr != null) {
      switch (modeStr) {
        case 'phone':
          overrideMode = FormFactorOverride.phone;
          break;
        case 'tablet':
          overrideMode = FormFactorOverride.tablet;
          break;
        case 'tv':
          overrideMode = FormFactorOverride.tv;
          break;
        default:
          overrideMode = FormFactorOverride.auto;
      }
      overrideModeNotifier.value = overrideMode;
    }
  }

  /// 设置并持久化用户手动覆盖模式
  static Future<void> setOverrideMode(FormFactorOverride mode) async {
    overrideMode = mode;
    overrideModeNotifier.value = mode;
    await AppDatabase.instance.putVar('sys_device_override_mode', mode.name);
  }

  /// 获取当前环境的权威物理设备形态 (单一事实源)
  static DeviceFormFactor getFormFactor(BuildContext context) {
    // 1. 优先尊重用户显式配置的手动覆盖模式
    switch (overrideMode) {
      case FormFactorOverride.phone:
        return DeviceFormFactor.phone;
      case FormFactorOverride.tablet:
        return DeviceFormFactor.tablet;
      case FormFactorOverride.tv:
        return DeviceFormFactor.tv;
      case FormFactorOverride.auto:
        break;
    }

    // 2. 桌面端平台判定 (Windows / macOS)
    if (!kIsWeb && (Platform.isWindows || Platform.isMacOS)) {
      return DeviceFormFactor.desktop;
    }

    final media = MediaQuery.of(context);
    final isLinux = !kIsWeb && Platform.isLinux;
    final isAndroidOrLinux = !kIsWeb && (Platform.isAndroid || Platform.isLinux);
    if (isAndroidOrLinux) {
      return resolveNonDesktopFormFactor(
        size: media.size,
        orientation: media.orientation,
        navigationMode: media.navigationMode,
        isLinux: isLinux,
      );
    }

    // 4. 其余触控平台（iOS / Web 等）平板判定 (shortestSide >= 600dp)
    if (media.size.shortestSide >= 600) {
      return DeviceFormFactor.tablet;
    }

    // 5. 常规手机判定 (shortestSide < 600dp)
    return DeviceFormFactor.phone;
  }

  /// 纯函数判定非桌面平台（Android / iOS / Linux 盒子 / Tablet）的设备形态
  ///
  /// 规则：
  /// - 明确的定向遥控器导航（`NavigationMode.directional`）直接认定为 TV；
  /// - 嵌入式 Linux 或符合 16:9 电视宽屏比例（`aspectRatio >= 1.72`、`width >= 960`、`shortestSide >= 540`）横屏认定为 TV；
  /// - 其余 `16:10` / `3:2` / `4:3` 等主流 Android 大尺寸触控平板保持 `tablet`，避免误入 TV 模式。
  @visibleForTesting
  static DeviceFormFactor resolveNonDesktopFormFactor({
    required Size size,
    required Orientation orientation,
    required NavigationMode navigationMode,
    bool isLinux = false,
  }) {
    if (navigationMode == NavigationMode.directional) {
      return DeviceFormFactor.tv;
    }
    final shortestSide = size.shortestSide;
    final aspectRatio = size.height > 0 ? size.width / size.height : 1.0;
    if (orientation == Orientation.landscape &&
        shortestSide >= 540 &&
        size.width >= 960 &&
        (isLinux || aspectRatio >= 1.72)) {
      return DeviceFormFactor.tv;
    }
    if (shortestSide >= 600) {
      return DeviceFormFactor.tablet;
    }
    return DeviceFormFactor.phone;
  }

  /// 根据设备形态给出退出全屏后应当恢复的默认屏幕方向列表
  static List<DeviceOrientation> preferredOrientationsFor(DeviceFormFactor formFactor) {
    if (formFactor == DeviceFormFactor.phone) {
      return const [DeviceOrientation.portraitUp];
    }
    return const [
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ];
  }

  /// 退出全屏后按当前设备形态恢复默认屏幕方向（仅手机锁定竖屏，平板恢复四向自由旋转）
  static Future<void> restoreDefaultOrientations(BuildContext context) {
    return SystemChrome.setPreferredOrientations(
      preferredOrientationsFor(getFormFactor(context)),
    );
  }

  /// 是否为电视 TV 盒子环境 (10-Foot 遥控器寻焦体验)
  static bool isTv(BuildContext context) {
    return getFormFactor(context) == DeviceFormFactor.tv;
  }

  /// 是否为平板大屏设备
  static bool isTablet(BuildContext context) {
    return getFormFactor(context) == DeviceFormFactor.tablet;
  }

  /// 是否为智能手机
  static bool isPhone(BuildContext context) {
    return getFormFactor(context) == DeviceFormFactor.phone;
  }

  /// 是否为桌面端系统
  static bool isDesktop(BuildContext context) {
    return getFormFactor(context) == DeviceFormFactor.desktop;
  }

  /// 获取当前屏幕/窗口尺寸级别 (响应分屏与窗口伸缩)
  static WindowSizeClass sizeClass(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    if (width < 600) return WindowSizeClass.compact;
    if (width < 840) return WindowSizeClass.medium;
    return WindowSizeClass.expanded;
  }

  /// 是否为紧凑型小窗口 (手机竖屏或平板分屏)
  static bool isCompact(BuildContext context) {
    return sizeClass(context) == WindowSizeClass.compact;
  }

  /// 是否为中等尺寸窗口
  static bool isMedium(BuildContext context) {
    return sizeClass(context) == WindowSizeClass.medium;
  }

  /// 是否为大屏展开窗口
  static bool isExpanded(BuildContext context) {
    return sizeClass(context) == WindowSizeClass.expanded;
  }

  /// 依据当前屏幕宽度动态计算海阔视界 60 栅格排版对应的物理列数
  /// 平板与电视上卡片自动等比扩展，杜绝过度拉伸或卡片巨大化
  static int getResponsiveColumnCount({
    required BuildContext context,
    required ArticleColType colType,
  }) {
    final size = sizeClass(context);
    final formFactor = getFormFactor(context);
    final isTvDevice = formFactor == DeviceFormFactor.tv;

    switch (colType) {
      case ArticleColType.movie3:
        if (isTvDevice) return 6; // TV 端大视野 6 列
        if (size == WindowSizeClass.expanded) return 5;
        if (size == WindowSizeClass.medium) return 4;
        return 3; // 手机紧凑 3 列

      case ArticleColType.movie2:
        if (isTvDevice) return 4;
        if (size == WindowSizeClass.expanded) return 4;
        if (size == WindowSizeClass.medium) return 3;
        return 2;

      case ArticleColType.movie1VerticalPic:
      case ArticleColType.movie1VerticalPicBlur:
      case ArticleColType.pic1Card:
        if (isTvDevice) return 3;
        if (size == WindowSizeClass.expanded) return 2;
        return 1;

      case ArticleColType.scrollButton:
      case ArticleColType.flexButton:
        if (isTvDevice) return 8;
        if (size == WindowSizeClass.expanded) return 6;
        if (size == WindowSizeClass.medium) return 4;
        return 2;

      case ArticleColType.textCenter1:
      case ArticleColType.input:
      default:
        return 1;
    }
  }

  /// 计算网格纵横比 (ChildAspectRatio)
  static double getChildAspectRatio({
    required BuildContext context,
    required ArticleColType colType,
  }) {
    switch (colType) {
      case ArticleColType.movie3:
      case ArticleColType.movie2:
        return 0.68; // 经典竖版 2:3 电影海报比例
      case ArticleColType.movie1VerticalPic:
      case ArticleColType.movie1VerticalPicBlur:
        return 1.8; // 横向大 Banner
      case ArticleColType.scrollButton:
      case ArticleColType.flexButton:
        return 3.0; // 药丸/方块按钮
      case ArticleColType.textCenter1:
        return 8.0;
      case ArticleColType.input:
        return 6.0;
      default:
        return 4.5;
    }
  }
}
