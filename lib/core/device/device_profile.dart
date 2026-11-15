import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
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
    final shortestSide = media.size.shortestSide;
    final isLandscape = media.orientation == Orientation.landscape;

    // 3. 权威 TV 电视盒子判定 (依据 Flutter 导航模式与 10-Foot 硬件特征)
    // - Flutter 引擎原生提供的 directional 导航模式是遥控器/D-Pad 定向键盘导航的标准标识
    // - Android 平台常驻横屏且短边大、比例符合 16:9/16:10 宽屏标准
    final isDirectionalNav = media.navigationMode == NavigationMode.directional;

    if (!kIsWeb && (Platform.isAndroid || Platform.isLinux)) {
      // 若系统明确上报为遥控器定向导航，则绝对为 TV
      if (isDirectionalNav) {
        return DeviceFormFactor.tv;
      }

      // Android 电视盒子启发式特征判定：
      // - 必须为固定横屏 (TV 绝无竖屏传感器)
      // - 逻辑短边 >= 540dp (常对应 1080P/4K 高倍率缩放)
      // - 逻辑长宽比 >= 1.5 (排除 4:3 工业屏)
      // - 窗口宽度 >= 960dp
      final aspectRatio = media.size.width / media.size.height;
      if (isLandscape && shortestSide >= 540 && media.size.width >= 960 && aspectRatio >= 1.5) {
        // 部分无触摸屏的机顶盒其 touchSlop 极大或无触控驱动
        // 在 auto 模式下作为高可信 TV 候选
        return DeviceFormFactor.tv;
      }
    }

    // 4. 平板电脑判定 (触控大屏, shortestSide >= 600dp 且非 TV)
    if (shortestSide >= 600) {
      return DeviceFormFactor.tablet;
    }

    // 5. 常规手机判定 (shortestSide < 600dp)
    return DeviceFormFactor.phone;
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
