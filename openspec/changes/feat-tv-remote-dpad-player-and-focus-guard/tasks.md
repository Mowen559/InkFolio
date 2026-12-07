# Tasks

## 1. 启动链路解耦与音频服务按需初始化

- [x] 1.1 移除 `lib/main.dart` 中的 `GlobalAudioService.instance.init()` 强制预热，改为由 `GlobalAudioService` 在首次播放调用时惰性初始化，消除空闲引擎句柄常驻。通过代码检查与音频播放调用链确认初始化时机。
- [x] 1.2 运行现存播放相关单元测试 `flutter test test/player_resume_pip_and_audio_test.dart` 确保音频与播放器生命周期无损。

## 2. 播放器双模遥控焦点态与底栏交互重构

- [x] 2.1 在 `lib/presentation/pages/player_page.dart` 中建立遥控器双模状态分发逻辑：在观影态（控制栏隐藏）下保持上/下调音量、左/右快进快退、OK 唤醒控制栏；在唤醒态（控制栏显示）下响应方向键下移进入底栏。
- [x] 2.2 在 `lib/presentation/pages/player_page.dart` 中将底栏各功能按钮（选集、倍速、清晰度、画面比例、弹幕开关）接入 `TvFocusable`，支持 D-Pad 左/右平滑移动、聚焦高亮轮廓及 OK 键呼出弹层/切换状态。
- [x] 2.3 确保控制栏激活态下按上键或超时离开时焦点安全切回主视口，运行 `flutter test` 确保播放器按键逻辑不破坏桌面与移动端触控交互。

## 3. TV 首页首焦与软键盘失焦自愈守卫

- [x] 3.1 在 `lib/presentation/pages/home/home_portal_view.dart`（及 `home_page.dart`）中为 TV 大屏模式增加页面挂载后的首焦锚定，默认将光标定位至顶部搜索栏或分类首项，防止光标倒置在底部卡片。
- [x] 3.2 在 `lib/presentation/pages/search_page.dart` 中为搜索输入框 `FocusNode` 挂载失焦守卫监听器：当软键盘收起导致全局焦点丢失变为空指针时，微任务自动补位聚焦回搜索框或搜索历史第一项，杜绝遥控器光标冻结。
- [x] 3.3 运行 OpenSpec 契约校验命令 `npx openspec validate --specs` 与 `npx openspec validate` 确认 100% 通过无漂移。

## 4. 视口二级栈帧加载态守卫与空态语义隔离

- [x] 4.1 在 `lib/presentation/pages/home_page.dart` 中对二级详情（detail）、子页面（subpage）与搜索（search）栈帧创建及刷新时显式管理 `PageFrame.isLoading = true`，并在数据解析完成或报错时准确结束。
- [x] 4.2 在 `lib/presentation/pages/home/home_portal_view.dart` 中为二级栈帧增加加载态守卫，在数据到达前的空窗期强制维持 SpinKit 加载动画，彻底消除“暂无数据”空占位图的闪烁；并为二级栈帧提供轻量级空状态文案与按钮。
- [x] 4.3 运行单元测试与 OpenSpec 校验确认 100% 通过。
- [x] 4.4 将 `lib/presentation/pages/home_page.dart` 内置的 `_buildHomePortal()` 与 `_buildEmptyPortalState()` 与加载态守卫规范深度对齐，在切规则（`_switchRule`）、切分类（`_onFilterSelected`）、切二级详情/子页面（`_forwardToDetail`/`_forwardToSubpage`）以及流式首屏（`onInitialResult` 校验 `displayable.isEmpty`）全程维持加载状态动画，根除页面间流转的空数据占位闪烁。

## 5. TV 播放器进度条遥控器寻焦与双层导航

- [x] 5.1 在 `lib/presentation/pages/player_page.dart` 中声明 `_progressBarFocusNode` 并将进度条组件包裹入 `TvFocusable`，提供电视端聚焦高亮态（高亮外边框、加大白色游标与发光光晕）。
- [x] 5.2 实现双层按键协同逻辑：底栏各按钮按向上键焦点上移至进度条；进度条聚焦时按左/右键执行 ±10 秒精准进度微调并显示 OSD 时间预览，按向下键回落到底部按钮，按向上键收起控制栏回归观影态。
- [x] 5.3 运行单元测试与 OpenSpec 校验确认 100% 通过无漂移。

## 6. 全链路起播首帧与断点对齐加载动画守卫 (Flutter & Electron)

- [x] 6.1 在 Flutter `deepcloud-client/lib/presentation/pages/player_page.dart` 中建立首帧与断点续播加载守卫状态（`_hasRenderedFirstFrame`）：始终挂载底层 `Video` 视口，在上层浮层覆盖 `_buildLoadingStage()` 并接入平滑淡出动画（280ms），仅在首帧实际解码渲染（`width > 0 && position > 0`）且断点 Seek 完成后淡出，消除起播黑屏。
- [x] 6.2 在 Electron `deepcloud-ui/src/components/video/hooks/player-engine/player-event-dispatcher.ts` 及 `video-player.tsx` 中完善起播等待状态守卫：在 `first-frame-rendered` 事件到达且 `tryAlignResume` 断点对齐完成前，维持 `isLoading`，杜绝加载动画过早消失。
- [x] 6.3 运行 Flutter 单元测试及 OpenSpec 校验，确保两端加载过渡平滑且规范 100% 通过。

## 7. 2026-12-06 TV 输入与遥控生命周期回归修复

- [x] 7.1 先复现 OK 无法重开键盘、返回焦点丢失、隐藏提交节点、搜索左键无效与手柄 A 确认失效五类失败。
- [x] 7.2 接入全局 TV 输入宿主，覆盖系统键盘重开、连接关闭后的原路由/原 FocusScope 安全恢复、输入编辑与空间寻焦分流、返回状态与监听器释放。
- [x] 7.3 修复输入提交按钮回调覆盖及隐藏节点，拆开搜索/范围按钮焦点，统一卡片键码与重复确认守卫。
- [x] 7.4 输入生命周期（18 项新增）与关联回归 14 套共 72/72 通过，8 文件 analyze 0 问题、OpenSpec 6/6 与变更严格校验、文件行数门禁通过，主仓双向台账 #651 已更新；无 ADB 设备，电视系统 IME 留待真机验收。
