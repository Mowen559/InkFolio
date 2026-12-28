import 'hiker_sidebar_secondary_pane.dart';

/// 负一屏侧边栏三阶递进形态
enum SidebarTier {
  /// 未登录或纯离线访客：本地纯净态
  localPure,

  /// 已登录普通用户（默认）：云端标准态
  cloudStandard,

  /// 已登录且在系统设置开启开发者模式：开发者工作态
  developer,
}

/// 侧边栏各区域可见性快照（纯数据，由认证态与开发者模式派生）
class SidebarVisibilityState {
  final SidebarTier tier;
  final bool isLoggedIn;
  final bool isOfflineOnly;
  final bool effectiveDeveloperMode;

  const SidebarVisibilityState({
    required this.tier,
    required this.isLoggedIn,
    required this.isOfflineOnly,
    required this.effectiveDeveloperMode,
  });

  /// 顶部账号/登录入口：仅纯离线访客隐藏；未登录展示单行登录入口，已登录展示个人账号卡
  bool get showProfileCard => !isOfflineOnly;

  /// 每日签到与通知栏：仅已登录用户展示
  bool get showCheckinBar => isLoggedIn;

  /// 广场（规则分享）：浏览与本地能力不依赖登录态，始终展示（发布/互动时才需登录）
  bool get showShareEntry => true;

  /// 开发者专区（能力底座 / 源管理 / 插槽台 / 工作台）：跟随开发者模式开关
  bool get showDeveloperSection => effectiveDeveloperMode;

  /// 开发者手册卡片：仅已登录且开启开发者模式展示
  bool get showDeveloperManual => effectiveDeveloperMode;
}

/// 属于开发者专区的一级侧栏分区集合
const Set<SidebarNavSection> developerOnlySidebarSections = {
  SidebarNavSection.capabilities,
  SidebarNavSection.sources,
  SidebarNavSection.slots,
  SidebarNavSection.more,
};

bool isDeveloperOnlySidebarSection(SidebarNavSection section) =>
    developerOnlySidebarSections.contains(section);

/// 依据账号态与开发者模式计算侧边栏三阶可见性（开发者模式不再受登录态硬门禁，避免退出/会话失效后侧栏条目突然消失）
SidebarVisibilityState resolveSidebarVisibility({
  required bool isLoggedIn,
  required bool isOfflineOnly,
  required bool developerModeEnabled,
}) {
  final effectiveDev = developerModeEnabled;
  final tier = effectiveDev
      ? SidebarTier.developer
      : (isLoggedIn ? SidebarTier.cloudStandard : SidebarTier.localPure);
  return SidebarVisibilityState(
    tier: tier,
    isLoggedIn: isLoggedIn,
    isOfflineOnly: isOfflineOnly,
    effectiveDeveloperMode: effectiveDev,
  );
}

/// 校验当前活动分区在最新可见性下是否仍然有效；失效时安全回退至「最近」
SidebarNavSection resolveEffectiveSidebarSection(
  SidebarNavSection current,
  SidebarVisibilityState visibility,
) {
  if (current == SidebarNavSection.invite ||
      current == SidebarNavSection.sponsor) {
    return SidebarNavSection.history;
  }
  if (current == SidebarNavSection.share && !visibility.showShareEntry) {
    return SidebarNavSection.history;
  }
  if (isDeveloperOnlySidebarSection(current) &&
      !visibility.showDeveloperSection) {
    return SidebarNavSection.history;
  }
  return current;
}
