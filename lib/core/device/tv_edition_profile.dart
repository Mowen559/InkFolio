import 'package:flutter/foundation.dart';
import 'device_profile.dart';

/// TV 专用版构建标识与功能隔离单一事实源
///
/// 通过编译期参数 `--dart-define=DEEPCLOUD_TV_BUILD=true`（与 Gradle `-Ptv=true` 成对）
/// 及前置初始化的 `DeviceProfile` 共同判定当前是否处于 TV 精简运行模式。
class TvEditionProfile {
  TvEditionProfile._();

  /// 编译期是否为 Android TV 专用构建包
  static const bool isTvBuild =
      bool.fromEnvironment('DEEPCLOUD_TV_BUILD', defaultValue: false);

  @visibleForTesting
  static bool? debugIsTvOverride;

  @visibleForTesting
  static void resetForTest() {
    debugIsTvOverride = null;
  }

  /// 当前进程是否处于 TV 运行模式（编译期 TV 专版优先，兼容真机 TV 硬件/手动覆写）
  static bool get isTvRuntime {
    if (debugIsTvOverride != null) return debugIsTvOverride!;
    if (isTvBuild) return true;
    return DeviceProfile.overrideMode == FormFactorOverride.tv ||
        (DeviceProfile.overrideMode == FormFactorOverride.auto &&
            (DeviceProfile.nativeCapabilities?.isTvHardware ?? false));
  }

  /// 是否在启动阶段预热 Python / Chaquopy 运行时（TV 盒子低端 eMMC 上严重阻塞）
  static bool get enablePythonPrewarm => !isTvRuntime;

  /// 是否默认启动端侧 MCP 网关与 52020 兼容服务（TV 端无本地 Agent 接管需求）
  static bool get enableAgentMcpServer => !isTvRuntime;

  /// 是否向系统同步动态桌面快捷方式（Android TV Launcher 不使用手机快捷方式）
  static bool get enableDynamicShortcuts => !isTvRuntime;

  /// 是否默认随启动开启局域网 RPC/同步服务（TV 端进同步页再按需开启；DLNA 投屏接收独立保留）
  static bool get enableAutoLanSyncServer => !isTvRuntime;

  /// 是否开启前台 2.5s 周期剪贴板检测与自动弹窗导入
  static bool get enableClipboardWatch => !isTvRuntime;

  /// 是否挂载应用内悬浮视频小窗并启用系统画中画 IPC/保活
  static bool get enableFloatingPip => !isTvRuntime;

  /// 是否在启动时并发拉取社区支持链接 / 赞赏配置等非首屏云端元数据
  static bool get enableStartupCloudMetaSync => !isTvRuntime;

  /// 是否在启动阶段自动触发云端/WebDAV 全量或增量拉取
  static bool get enableStartupAutoPullSync => !isTvRuntime;

  /// 是否在首屏弹出更新日志门禁弹窗（TV 端易抢占 D-Pad 焦点）
  static bool get enableStartupChangelogGate => !isTvRuntime;

  /// 是否允许退出播放器后在后台预热第二个闲置 libmpv 解码器实例
  static bool get enableWarmPlayerSlot => !isTvRuntime;

  /// 是否展示依赖 CAMERA 权限的扫码入口
  static bool get enableCameraScanner => !isTvRuntime;

  /// 是否展示依赖相册写入/权限的 WebView 保存图片与设为头像操作
  static bool get enableMediaStoreImageActions => !isTvRuntime;

  /// 全局图片缓存数量上限（TV 低内存盒子收敛至 160 张，避免 OOM/GC 卡顿）
  static int get imageCacheMaxSize => isTvBuild ? 160 : 300;

  /// 全局图片缓存字节上限（TV 低内存盒子收敛至 24 MiB）
  static int get imageCacheMaxBytes => (isTvBuild ? 24 : 40) << 20;
}
