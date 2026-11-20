# Proposal

## Why

在 Android TV 智能电视（如雷鸟鹏 7）及电视盒子等客厅大屏环境中，用户使用遥控器方向键（D-Pad）在视频播放和浏览源首页时遇到了严重受阻的交互缺陷：
1. 播放视频时，方向键被音量增减和快进快退全局拦截，控制栏上的倍速、画质、比例、选集等关键功能项因缺少 TV 焦点树支撑而完全无法被遥控器触达；
2. 进入源首页时光标倒挂在底部卡片，需逐个往上按才能到达顶部搜索栏；在搜索框激活电视软键盘后若停顿或按返回键收起，页面全局焦点丢失变为空指针，导致遥控器所有方向键完全失去响应（光标冻结）。

为保障 10-Foot 大屏交互标准的连贯性，亟需重构播放器遥控器双模控制机制，并为 TV 端页面与搜索输入流建立全生命周期的首焦与失焦自愈守卫。

## What Changes

1. **播放器遥控器双模焦点态 (Dual-mode Player Remote Control)**：
   - **观影态 (`!_showControls`)**：保持遥控器上/下键调音量、左/右键快进快退 10 秒、OK 键唤出控制栏、菜单键（Menu / ≡）直达选集抽屉的极简快捷体验；
   - **控制栏激活态 (`_showControls == true`)**：方向键控制权转交底栏交互区，按「下键」使高亮光标落入控制栏，按「左/右键」在选集、倍速、清晰度、画面比例、弹幕开关等功能按钮间平滑切换；按「OK 键」触发该项功能或呼出选择菜单；按「上键」或等待 3 秒超时后光标自动退出底栏并平滑隐匿。
2. **源首页与搜索页 TV 首焦与失焦守护 (TV Focus Guard)**：
   - **首焦防倒挂**：在 TV 模式下加载源首页数据时，显式将初始光标锚定在顶部搜索框或首个分类/卡片，彻底根除倒着从下往上浏览的问题；
   - **软键盘失焦自愈**：在搜索输入框收起软键盘（IME Dismiss）或用户按遥控器返回键时，增加焦点守卫监听，兜底重新请求焦点并恢复光标高亮，杜绝全局 PrimaryFocus 为空引起的遥控器死锁冻结。
3. **播放引擎后台预热按需懒加载 (Lazy Engine Init)**：
   - 优化 `lib/main.dart` 启动流，移除对 `GlobalAudioService.instance.init()` 的无条件强行预热，改为播放时懒加载，消除空闲状态下驻留 libmpv 句柄及潜在并发资源争抢隐患。

## Capabilities

### New Capabilities
<!-- 无新增能力领域，全部沿用现有 media 与 client 规范 -->

### Modified Capabilities
- `media/player-core`: 增加电视大屏环境下的遥控器控制栏双模焦点导航规范，支持 D-Pad 在控制栏各项操作按钮间寻焦与选择。
- `client/adaptive-runtime`: 增加 TV 10-Foot 页面级首焦锚定与系统软键盘退出时的失焦自愈守卫规范。

## Impact

- 影响模块：
  - `lib/presentation/pages/player_page.dart`（播放器键盘事件分流、底栏按钮 TvFocusable 改造与双模焦点状态机）
  - `lib/presentation/pages/home_page.dart` / `home_portal_view.dart`（源首页初始首焦与搜索栏焦点守卫）
  - `lib/presentation/pages/search_page.dart`（TV 输入法软键盘关闭后的焦点恢复）
  - `lib/main.dart`（AudioService 启动预热按需懒加载）
- 兼容性：100% 保持手机、平板与桌面键鼠/触控交互逻辑，仅在 TV 模式或接收到 D-Pad 方向键输入时激活增强焦点体验。
