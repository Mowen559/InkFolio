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

- [ ] 4.1 在 `lib/presentation/pages/home_page.dart` 中对二级详情（detail）、子页面（subpage）与搜索（search）栈帧创建及刷新时显式管理 `PageFrame.isLoading = true`，并在数据解析完成或报错时准确结束。
- [ ] 4.2 在 `lib/presentation/pages/home/home_portal_view.dart` 中为二级栈帧增加加载态守卫，在数据到达前的空窗期强制维持 SpinKit 加载动画，彻底消除“暂无数据”空占位图的闪烁；并为二级栈帧提供轻量级空状态文案与按钮。
- [ ] 4.3 运行单元测试与 OpenSpec 校验确认 100% 通过。
