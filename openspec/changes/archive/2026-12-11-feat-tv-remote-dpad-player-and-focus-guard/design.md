# Design

## Context

在 Android TV 智能大屏（10-Foot UI）环境下，用户主要依赖物理遥控器的十字方向键（D-Pad Up/Down/Left/Right）、确定键（Select / Center / Enter）、返回键（Back / Escape）与菜单键（Menu / ContextMenu）进行交互。
当前客户端实现中存在三项架构与状态机瓶颈：
1. **播放器输入拦截与焦点树断裂**：`PlayerPage` 顶层 `KeyboardListener` 独占拦截了方向键事件，硬编码执行音量加减与快退快进。底部的操作控制栏（选集、倍速、清晰度、比例、弹幕开关）缺乏 `Focus` 节点接入与可见性联动，遥控器无法将焦点探入底部控制区。
2. **列表动态挂载导致首焦错位**：首页源内容为异步流式或分页拉取渲染，Flutter 默认的焦点遍历策略在子组件挂载时易将焦点附加至后挂载的底部卡片，导致焦点倒置。
3. **软键盘生命周期引起的焦点孤岛**：TV 版输入法（IME）在被用户取消或按下 Back 键退出时，`TextField` 触发 `unfocus()` 导致全局 `primaryFocus == null`，方向键事件被丢弃，造成光标死锁。
4. **音频引擎常驻占用**：`GlobalAudioService` 在启动时即刻初始化底层播放引擎，在特定生命周期下持有跨进程或本地 native 句柄，需改为纯惰性懒加载模式。

## Goals / Non-Goals

**Goals:**
- **播放器双模遥控状态机**：
  - 隐蔽态（纯观影态）：上/下键调音量，左/右键步进快进/快退，OK 键呼出控制栏，Menu 键直达选集。
  - 唤醒态（控制栏展开）：光标自动或通过下键进入底部按钮组；左/右键在功能按钮（选集、倍速、画质、比例、弹幕）之间平滑转移并具备 TV 聚焦高亮轮廓；OK 键触发该功能或打开弹出抽屉；上键或超时离开控制栏返回观影态。
- **TV 首焦稳定锚定**：
  - 首页或源详情页挂载完成后，TV 模式下首焦无条件定位在顶部搜索栏或分类栏第一项。
- **软键盘退出失焦守卫**：
  - 监听软键盘状态变化或搜索框失去焦点事件，当检测到焦点悬空时，自动将焦点回退至搜索输入框或最近的搜索建议/历史卡片。
- **音频引擎惰性初始化**：
  - 消除 `main.dart` 启动时显式 `init()`，在实际业务初次调用音频播放时触发初始化。

**Non-Goals:**
- 不改变移动端手势触控（滑动进度、滑动调节亮度/音量）与桌面端鼠标悬浮/点击行为。
- 不引入外部庞大的焦点管理第三方库，复用 Flutter 原生 `Focus` / `FocusScope` / `TvFocusable` 基础架构。
- 不在此变更中修改核心解码内核（`media_kit`）内部底层 C 逻辑。

## Decisions

### Decision 1: 播放器控制层使用双模状态分发器 (Dual-Mode Remote Dispatcher)

- **方案选择**：在 `PlayerPage` 的键盘事件监听层维护 `_focusOnControls` 布尔状态与底栏 `FocusScope` / `FocusNode`。
  - 当 `_showControls == false`：所有方向键路由至观影行为（音量调节与进度 Seek），OK 键切换 `_showControls = true` 并重置隐藏倒计时。
  - 当 `_showControls == true`：
    - 若此时用户按下 `arrowDown` 或初次呼出：焦点转移至控制栏容器；
    - 控制栏内部各功能按钮（选集、倍速、清晰度、比例、弹幕）使用 `TvFocusable` 封装，支持左右切换与 OK 键激发；
    - 按 `arrowUp` 或底栏失焦：焦点切回顶层主播放视口，恢复观影态快捷键。
- **对比与权衡**：
  - *备选方案 A*：始终让控制栏按钮常驻接受焦点。缺点：当控制栏淡出隐藏后，用户盲按方向键若误中隐藏按钮会引发非预期操作或卡顿。
  - *决策依据*：双模状态与 `_showControls` 深度绑定，只在控制栏可见时激活底栏焦点树，最为直观且符合各主流电视播放器交互标准。

### Decision 2: TV 首页首焦与软键盘失焦守卫 (TV Focus Guard)

- **方案选择**：
  - 首页顶部搜索栏配置首选 `FocusNode`，在 `WidgetsBinding.instance.addPostFrameCallback` 中判定当前平台若为 TV / Android 大屏模式，主动触发 `requestFocus()`。
  - `SearchPage` 中为 `FocusNode` 挂载 `addListener`，当从获得焦点转变为失去焦点，且未发生路由跳转或页面未销毁时，利用微任务延迟校验 `FocusManager.instance.primaryFocus`；若为空，立即重新拉回当前页面的安全焦点目标（如搜索输入框或搜索建议第一项）。
- **对比与权衡**：
  - *备选方案 A*：拦截系统的 Back 物理按键事件重新分配焦点。缺点：无法覆盖软键盘自身提供的 "关闭/完成" 按钮或软键盘超时自动收起场景。
  - *决策依据*：在 `FocusNode` 层面监听与失焦兜底能够彻底覆盖所有软键盘被动关闭的场景。

### Decision 3: AudioService 纯按需延迟加载 (Lazy Load on Demand)

- **方案选择**：
  - 移除 `lib/main.dart` 中的 `GlobalAudioService.instance.init()`。
  - 在 `GlobalAudioService` 内部，将 `init()` 改为幂等内部守护方法 `_ensureInitialized()`，并在所有公共播放调用（如 `play()`、`loadTrack()`）入口自动先验与按需初始化。
- **决策依据**：彻底杜绝非音频使用场景下的后台资源与原生句柄占用，提升启动速度与干净度。

## 2026-12-06 既有 TV 输入契约缺陷修复

- `main.dart` 的 Navigator 外层挂载单一 `TvRemoteInputHost`，覆盖规则输入、搜索、登录/设置表单及弹窗内的 `TextField` / `TextFormField`，不新增空白焦点停靠节点。全局监听器随宿主销毁注销，并按所属宿主与 TV 设备形态过滤。
- OK 唤键盘使用 [EditableTextState.requestKeyboard](https://api.flutter.dev/flutter/widgets/EditableTextState/requestKeyboard.html)，确保已经聚焦但键盘隐藏时仍能重新打开连接；仅在键盘隐藏且没有组词时接管确认键。IME 的 done/search 动作仍按字段原回调提交。
- 输入连接关闭后仅在原路由、原 FocusScope 缺少有效叶子焦点时恢复输入焦点，调用 `consumeKeyboardToken()` 防止焦点恢复再次拉起 IME。有效控件已经接管焦点、弹窗/路由切换、原控件销毁或禁用时不恢复。IME 可见高度变化记录关闭状态，允许下一次返回直接传播。
- 方向键导航与软键盘编辑分流：保留可见 IME/中文组词、文本内光标移动与非折叠选区；键盘隐藏时使用空间寻焦，并在无方向目标时保留有效的前后遍历兜底。
- `TvFocusable` 的 `Focus` 会设置节点回调，因此搜索与规则输入提交按钮显式通过 `onCustomKeyEvent` 接入左右导航；搜索与范围按钮改为平级焦点，内部 `FilledButton` 保留触控但排除重复聚焦。
- `TvFocusable` 复用 `TvRemoteKeyMapper`，补齐手柄 A / info 等品牌键码，并在自定义拦截前验证主焦点、消费重复确认事件。隐藏提交按钮不再请求其脱离焦点树的节点。
- 永久回归资产：`test/features/tv_input_remote_lifecycle_test.dart`；本机无 ADB 设备，框架测试不替代电视系统 IME 的真机验收。

## Risks / Trade-offs

- **[Risk] 控制栏聚焦超时冲突**：控制栏处于聚焦编辑状态时若计时器触发隐藏，可能导致焦点强行跳出。
  - *Mitigation*：当 `_focusOnControls == true` 时，暂停或在每次方向键/确认键交互时重置自动隐藏计时器（延长至 5~8 秒）。
- **[Risk] 软键盘失焦自愈死循环**：若用户主动按返回键退出搜索页，失焦自愈若强行抢占焦点可能会阻碍页面 Pop 返回。
  - *Mitigation*：失焦守卫仅在页面处于 `mounted` 且非 `Route.isCurrent == false` 时才进行守卫；在 `WillPopScope` / `PopScope` 返回处理中先将守卫注销。
