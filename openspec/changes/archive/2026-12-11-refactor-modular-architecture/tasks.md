# 任务清单: 移动端全端架构模块化解耦与大文件治理 (tasks.md)

## 任务 1: Git 仓库大文件清理与忽略规则完善
- [x] 1.1 从 Git 追踪中移出根目录二进制残留文件 `quickjs_c_bridge.dll` 并追加至 `.gitignore`
- [x] 1.2 清理测试 dump 文件 `test/yunpan_dump.json`，确保仓库纯净
- [x] 1.3 提交并同步至远程分支验证

## 任务 2: 核心规则沙箱模块化解耦 (`lib/core/engine/`)
- [x] 2.1 抽取 `HikerCryptoBridge`，封装 MD5、SHA、Base64、AES、RSA 原生实现
- [x] 2.2 抽取 `HikerDomBridge`，封装 DOM/XPath 原生解析与注入
- [x] 2.3 抽取 `HikerStorageBridge`，封装变量存取与 Cookie 管道同步
- [x] 2.4 抽取 `HikerDslBuilder`，封装 URLBuilder 与 DSL 链式语法生成
- [x] 2.5 重构 `HikerJsEngine` 为轻量 Facade 门面，保证对外 API 100% 兼容
- [x] 2.6 运行单测与集成测试验证功能无损

## 任务 3: 卡片解析器分治重构 (`lib/presentation/components/col_types/`)
- [x] 3.1 拆分操作按钮流组件 `ActionButtonGroup` (`scroll_button`, `flex_button`)
- [x] 3.2 拆分海报多列卡片组件 `MovieCardTile` (`movie_1/2/3`, `banner`) 与 `PicCardTile` (`pic_1/2/3`)
- [x] 3.3 拆分交互输入组件 `InteractiveInputTile` (`input`, 验证码/搜索表单)
- [x] 3.4 拆分长文本与富文本组件 `TextLayoutTile` (`text_1..5`, `rich_text`, `long_text`) 及 `IconCardTile`、`MediaWebviewTile`
- [x] 3.5 瘦身 `ColTypeResolver` 仅保留 60 栅格布局分发逻辑，行数从 2657 行大幅收敛至 240 行
- [x] 3.6 运行 UI 流体布局测试验证无损，43 项全量测试 100% 绿色通过

## 任务 4: 主页视图与控制器解耦 (`lib/presentation/pages/home/`)
- [x] 4.1 拆分页面栈导航管理器 `HomeNavigationStack`
- [x] 4.2 拆分多维分类筛选条 `HomeCategoryFilterBar`
- [x] 4.3 拆分负一屏抽屉组件 `HomeMinusOneDrawer`
- [x] 4.4 瘦身 `HomePage` 顶层生命周期与布局编排，消除巨石组件

## 任务 5: 全量回归测试与 OpenSpec 校验归档
- [x] 5.1 运行全量测试套件确保 100% 通过
- [x] 5.2 运行 `openspec validate` 确保符合规范
- [x] 5.3 提交并推送至 `feature/optimize-large-files` 远程分支

## 任务 6: 播放器核心页面与组件解耦 (`lib/presentation/pages/player/`)
- [x] 6.1 抽取 `PlayerTopBar`，封装顶部标题、返回导航与宽窄屏自适应工具栏
- [x] 6.2 抽取 `PlayerBottomBar`，封装播放进度滑动条、时间指示与快进/切集控制
- [x] 6.3 抽取 `PlayerGestureDetector`，封装音量、亮度、进度划动与双击/长按手势
- [x] 6.4 抽取 `PlayerEpisodeDrawer`，封装选集矩阵、分段滑动与批量离线下载抽屉
- [x] 6.5 抽取 `PlayerStateViews`，封装加载状态、缓冲气泡、OSD 指示器与播放错误重试卡片
- [x] 6.6 抽取 `PlayerSettingsSheets`，封装弹幕偏好与小屏幕播放高级设置底板
- [x] 6.7 瘦身 `PlayerPage` 顶层，行数从 3299 行收敛至 1785 行，运行全量测试确保功能无损

## 任务 7: 影视详情页与选集缓存解耦 (`lib/presentation/pages/detail/`)
- [x] 7.1 抽取 `DetailBatchDownloadSheet`，封装批量选集缓存底部抽屉、正反全选与后台下载队列触发
- [x] 7.2 抽取 `DetailHeroHeader`，封装封面大图、标题标签、简介展开收起与收藏/分享操作栏
- [x] 7.3 抽取 `DetailEpisodeGrid`，封装选集分组、多线路秒播聚合标签、正倒序与剧集卡片网格
- [x] 7.4 瘦身 `DetailPage` 顶层，行数从 1545 行收敛至 1025 行，运行测试确保 100% 绿灯无损

## 任务 8: 沙箱运行时内核模块化分治 (`lib/core/engine/sandbox/`)
- [x] 8.1 抽取 `HikerMicroKernelScript`，封装 QuickJS BigInt 与 ES2022+ 垫片脚本
- [x] 8.2 抽取 `HikerEnvDomScript`，封装海阔预置变量、动态 DOM 与结果回传契约
- [x] 8.3 抽取 `HikerEnvDslScript`，封装全功能链式 DSL 构造器与 `fy_bridge_app` 桥梁
- [x] 8.4 抽取 `HikerEnvStorageScript`，封装 `storage0`、Android 类模拟与云口令解析
- [x] 8.5 瘦身 `HikerSandboxKernel` 为组装门面，行数从 2457 行收敛至 62 行，测试 100% 绿灯无损

## 任务 9: 门户首页视图与业务分治 (`lib/presentation/pages/home/`)
- [x] 9.1 抽取 `HomeRulePickerSheet`，封装小程序规则切换底板与规则管理入口
- [x] 9.2 抽取 `HomeItemContextMenu`，封装长按条目上下文菜单（复制链接/标题、打开网页、收藏）
- [x] 9.3 抽取 `HomePortalView`，封装 60 栅格流体布局门户核心列表与下拉刷新
- [x] 9.4 瘦身 `HomePage` 顶层，行数从 2395 行收敛至 1787 行，全量 41 项测试 100% 绿灯无损

## 任务 10: 搜索页视图与多源聚合解耦 (`lib/presentation/pages/search/`)
- [x] 10.1 抽取 `SearchScopeSelectorDialog`，封装多源聚合、分类筛选与规则多选弹窗
- [x] 10.2 抽取 `SearchHistoryView`，封装搜索历史记录、热门推荐词条与一键清空
- [x] 10.3 抽取 `SearchRuleFilterBar`，封装单源/全网聚合切换与横向规则标签滑动条
- [x] 10.4 瘦身 `SearchPage` 顶层，行数从 1381 行大幅收敛至 713 行，全量 39 项测试 100% 绿灯通过

## 任务 11: 动作路由器与解析器模块化解耦 (`lib/core/router/`)
- [x] 11.1 抽取 `ActionModels`，封装 Navigation、ScriptAction、PlaybackEntry、UrlWithHeaders 等实体模型与枚举
- [x] 11.2 抽取 `ActionDialogHelper`，封装 input 提示框、select 底部选单与 confirm 确认对话框
- [x] 11.3 抽取 `ActionScriptHandler`，封装内联 JS、lazyRule 与验证码过盾异步执行管道
- [x] 11.4 抽取 `ActionMediaParser`，封装多媒体直链嗅探、Header 提取与复合播放载荷解析
- [x] 11.5 瘦身 `HikerActionDispatcher` 与 `HikerActionParser` 为轻量门面，全量测试验证 100% 绿灯无损

## 任务 12: 数据库服务模块化分治 (`lib/core/database/`)
- [x] 12.1 抽取 `RuleDao`，封装视界小程序/规则增删改查、排序与批量导入导出
- [x] 12.2 抽取 `FavoriteHistoryDao`，封装足迹、播放进度、收藏夹数据持久化
- [x] 12.3 抽取 `VariableDao`，封装 storage0 / 规则变量键值存取
- [x] 12.4 瘦身 `AppDatabase` 为统一中枢门面，行数从 1,191 行大幅收敛，测试 100% 绿灯无损

## 任务 13: JS 引擎通信桥与代码处理器解耦 (`lib/core/engine/`)
- [x] 13.1 抽取 `JsCodeSanitizer` (`lib/core/engine/bridge/js_code_sanitizer.dart`)，封装 AST/Token 扫描、顶层 return 补全与参数重定义修复
- [x] 13.2 抽取 `EngineFileSystemBridge` (`lib/core/engine/bridge/engine_filesystem_bridge.dart`)，封装沙箱文件路径解析与 CRUD 通道
- [x] 13.3 抽取 `EngineRuleLookupBridge` (`lib/core/engine/bridge/engine_rule_lookup_bridge.dart`)，封装跨规则/模板代码查找与协议同步解析
- [x] 13.4 抽取 `EngineNetworkBridge` (`lib/core/engine/bridge/engine_network_bridge.dart`)，封装同步/异步网络抓取通道与 WAF 验证码嗅探
- [x] 13.5 抽取 `EngineSystemBridge` (`lib/core/engine/bridge/engine_system_bridge.dart`)，封装页面参数、系统日志、Toast与密钥通道
- [x] 13.6 瘦身 `HikerJsEngine` 并提供 `JsEngine` / `RuleEngine` 中立别名，行数大幅收敛至 537 行，全量测试验证 100% 绿灯无损

## 任务 14: 播放器控制层与交互底板深度解耦 (`lib/presentation/pages/player/`)
- [x] 14.1 抽取 `PlayerTrackController` (`lib/presentation/pages/player/player_track_controller.dart`)，封装清晰度、音轨、字幕多轨道切换
- [x] 14.2 抽取 `PlayerDownloadManager` (`lib/presentation/pages/player/player_download_manager.dart`)，封装全选/反选与批量离线下载底板
- [x] 14.3 抽取 `PlayerResumeController` (`lib/presentation/pages/player/player_resume_controller.dart`)，封装断点续播 OSD 提示与脱机足迹静默持久化
- [x] 14.4 抽取 `PlayerKeyboardController` 与 `PlayerViewportOverlay`，瘦身 `PlayerPage` 顶层，测试验证 100% 绿灯无损

## 任务 15: 首页门户业务状态机与交互解耦 (`lib/presentation/pages/home/`)
- [x] 15.1 抽取 `HomeCaptchaHandler` (`lib/presentation/pages/home/home_captcha_handler.dart`)，封装验证码过盾弹窗、免密输入与拦截流转
- [x] 15.2 抽取 `HomeRuleStateManager` (`lib/presentation/pages/home/home_rule_state_manager.dart`)，封装规则求值生命周期、分类与多级 Frame 栈管理
- [x] 15.3 抽取 `HomeMediaHandler` (`lib/presentation/pages/home/home_media_handler.dart`)，封装卡片点击分发、嗅探与多媒体直开跳转
- [x] 15.4 瘦身 `HomePage` 顶层，行数从 1,951 行收敛至 536 行，测试验证 100% 绿灯无损

## 任务 16: 影视详情与多模态阅读选集流转解耦 (`lib/presentation/pages/detail/`)
- [x] 16.1 抽取 `DetailPlaybackRouter` (`lib/presentation/pages/detail/detail_playback_router.dart`)，封装多模态媒体 (视频/音频/Txt/小说/漫画) 分流与防重入守卫
- [x] 16.2 抽取 `DetailRuleLoader` (`lib/presentation/pages/detail/detail_rule_loader.dart`)，封装二级规则链执行、选集聚类收敛与历史续播自愈
- [x] 16.3 瘦身 `DetailPage` 顶层，行数从 1,027 行收敛至 513 行，测试验证 100% 绿灯无损

## 任务 17: 播放器媒体流解析、事件协调与窗口系统二期解耦 (`lib/presentation/pages/player/`)
- [x] 17.1 抽取 `PlayerSourceResolver` (`lib/presentation/pages/player/player_source_resolver.dart`)，封装多线路测速、M3U8 清晰度探测、断点起播与切轨逻辑
- [x] 17.2 抽取 `PlayerStreamCoordinator` (`lib/presentation/pages/player/player_stream_coordinator.dart`)，封装底层 7 条媒体流监听、防冲刷守卫与异常自愈退避
- [x] 17.3 抽取 `PlayerWindowController` (`lib/presentation/pages/player/player_window_controller.dart`)，封装跨平台全屏、亮度、屏幕方向、画中画移交与退出足迹上报
- [x] 17.4 深度瘦身 `PlayerPage` 顶层（1,475 行 → 915 行，累计降幅 48.7%），彻底清零全库千行文件，25 项播放器全链路测试 100% 绿灯无损

## 任务 18: 规则管理门户弹窗、分组治理与卡片组件解耦 (`lib/presentation/pages/rules/`)
- [x] 18.1 抽取 `RuleGroupDialogs` (`lib/presentation/pages/rules/rule_group_dialogs.dart`)，封装分组切换底板、新建分组与安全删除迁移管理弹窗
- [x] 18.2 抽取 `RuleImportDialog` (`lib/presentation/pages/rules/rule_import_dialog.dart`)，封装口令导入弹窗、剪贴板读取、导入进度反馈与删除确认
- [x] 18.3 抽取 `RuleManagerCard` (`lib/presentation/pages/rules/rule_manager_card.dart`)，封装分组筛选胶囊条、空状态引导与 TV 可聚焦规则卡片
- [x] 18.4 瘦身 `RulesManagerPage` 顶层，行数从 972 行收敛至 251 行（降幅 74.2%），14 项规则管理测试 100% 绿灯无损

## 任务 19: TXT 阅读器与聚合搜索门户深度解耦 (`lib/presentation/pages/reader/` & `search/`)
- [x] 19.1 抽取 `TxtChapterParser` 与 `TxtReaderOverlays` (`lib/presentation/pages/reader/`)，封装大文本编码识别、智能分章、阅读模式视图、护眼控制面板与目录抽屉
- [x] 19.2 瘦身 `TxtReaderPage` 顶层（738 行 → 332 行，降幅 55.0%），保持 `TxtChapter` 导出兼容
- [x] 19.3 抽取 `SearchEngineController` 与 `SearchAppBar`/`SearchSuggestionsOverlay` (`lib/presentation/pages/search/`)，封装多源限流并发搜索调度、联想词拉取、顶栏双段胶囊与 60 栅格结果流
- [x] 19.4 瘦身 `SearchPage` 顶层（717 行 → 381 行，降幅 46.9%），19 项阅读器与搜索专项测试 100% 绿灯无损

## 任务 20: 内置浏览器过盾嗅探与防盗链图像组件解耦及能力强化 (`lib/core/browser/` & `lib/presentation/components/image/`)
- [x] 20.1 拆解 `HikerBrowserService`（709 行 → 82 行）为 `BrowserCaptchaModal`、`HeadlessMediaSniffer` 与 `InAppBrowserPage`，修复 UA 误回退 `content-type` 与嵌套播放壳优先级缺陷，增强 XHR/Fetch Hook 嗅探、广告流过滤打分排序、浏览器前进后退与恶意协议拦截，导出 `BrowserService` 别名
- [x] 20.2 拆解 `HikerImage`（703 行 → 205 行）为 `ImageUrlResolver` 与 `ImageFallbackFetcher`，修复知乎超清提纯丢失扩展名缺陷与假 LRU 问题，强化真实 LRU + 48MB/240 条双阈值淘汰、30s 失败负缓存熔断、ICO/SVG 魔数识别与统一图床 Referer 推理，导出 `SecureNetworkImage` / `ImageUrlSpec` 别名
- [x] 20.3 补充 `browser_and_image_enhancement_test.dart` 专项单测，与既有图像/轮播/过盾共 32 项测试 100% 绿灯验证通过

## 任务 21: 规则与子口令导入引擎深度重构与核心缺陷根治 (`lib/core/market/`)
- [x] 21.1 修复 `HikerRule.fromJson` 同毫秒主键撞车覆盖缺陷，升级为基于标题 SHA-256 的确定性唯一 ID 生成策略，杜绝批量导入小程序丢失
- [x] 21.2 抽取 `RuleCloudPasteResolver` 与 `RuleCommandSplitter`，彻底根治 `firstMatch` 单条截断问题，支持多条云口令、多条标准口令、并排 JSON 与混合合集包的逐条容错完整拆包
- [x] 21.3 抽取 `RuleSubcommandImporter`，实现云口令嵌套 `@import=` 路由、两阶段拓扑导入（先主后子）、`page_rule` 子页面合并进母体 `pages`、`js_url`/`file_url` 沙箱文件落地及 `@import=` 沙箱 `input` 注入与真实文件系统双写
- [x] 21.4 瘦身 `RuleImportService` 顶层（651 行 → 474 行），补充批量多小程序导入与子口令注入主程序专项单测，21 项规则导入/分组全链路测试 100% 绿灯通过

## 任务 22: JS 沙箱环境变量 DOM 与存储运行时脚本解耦及能力强化 (`lib/core/engine/sandbox/`)
- [x] 22.1 拆解 `HikerEnvDomScript`（787 行 → 49 行）为 `SandboxContextScript`（255 行）与 `SandboxUiActionsScript`（234 行），补齐 `updateItem(item)` 单参重载、`findItemsByCls`/`hasItem`、`batchExecute` 进度计数自增、`setError`/`getResult`/`clearResult` 及中立别名 `SandboxDomScript`
- [x] 22.2 拆解 `HikerEnvStorageScript`（743 行 → 14 行）为 `SandboxStorageScript`（196 行）与 `SandboxRuntimeShims`（235 行），清除违反零内置红线的第三方硬编码配置与伪造条目，修复 `readFile` 磁盘优先读与相对路径支持、URL-Safe Base64 & `atob`/`btoa`、`putMyVar` 命名空间隔离、`buildUrl` 同名参数去重、`parsePaste` 密码与 HTML 实体解码、`java.net.URLEncoder`/`URLDecoder`/`UUID` 垫片及 `HikerShimBridge` 恢复 `storage0.hasItem`
- [x] 22.3 补充 `sandbox_env_scripts_enhancement_test.dart` 真实 QuickJS 沙箱执行单测，24 项沙箱/引擎/子口令全链路测试 100% 绿灯通过

## 任务 23: 内嵌 Web 容器解耦重构与交互/嗅探/桥接能力深度提升 (`lib/presentation/components/webview/`)
- [x] 23.1 抽取 `EmbeddedWebviewConfig` (`lib/presentation/components/webview/embedded_webview_config.dart`)，支持 `extra` 自定义请求头 (`headers`/`header`)、`blockRules` 广告拦截、`jsLoadingInject` 提前注入、`showToolbar` 沉浸模式、`autoPlaySniffed` 策略及 UA 解析，并集成多流嗅探打分与广告/探针流过滤 (`SniffedMediaPool`)
- [x] 23.2 抽取 `EmbeddedWebviewBridge` 与 `EmbeddedWebviewScripts` (`lib/presentation/components/webview/`)，补齐 `fy_bridge_app`/`fba` 全量桥接 (`readFile`/`fileExist`/`deleteFile`/`copy`/`getMyVar`/`putMyVar`/`clearVar`/`openMedia`/`refreshX5WebView`) 与 XHR/Fetch 实时媒体流嗅探 Hook，复用 `EngineFileSystemBridge.resolveHikerFile`、`HikerStorageBridge.updateVarMemoryCache` 及去重 `HybridCookieBridge` + `HikerNetworkBridge` 双向 Cookie 同步
- [x] 23.3 抽取 `EmbeddedWebviewChrome` (`lib/presentation/components/webview/embedded_webview_chrome.dart`)，升级顶部工具栏（动态实时地址、消除极窄屏 `Row` 溢出、复制当前链接、加载中停止切换、UA 切换、一键同步 Cookie 反馈）、多流选择媒体胶囊与主帧错误蒙层
- [x] 23.4 瘦身 `HikerEmbeddedWebview` 顶层（621 行 → 368 行）并导出中立别名 `EmbeddedWebview`，修复 `onReceivedError` 误因广告子资源覆盖整页与 `didUpdateWidget` 忽略 URL 变更缺陷，补充专项单元测试验证全链路 23 项测试 100% 绿灯通过

## 任务 24: 移动端全机型兼容性根治（去 curl 纯 Dart 同步网络桥 + 持久化沙箱目录 + Android 原生加固）
- [x] 24.1 抽取纯 Dart 零外部进程 HTTP 执行器 `MobileSyncHttpTransport` (`lib/core/engine/mobile_sync_http_transport.dart`)，支持自签证书穿透、自动解压、GET/POST/PUT/DELETE、`redirect: false` 捕获 302 Location、`toHex: true`、`withHeaders: true` 标准信封、Set-Cookie 双向回写 `HybridCookieBridge` 与 GitHub 镜像容错
- [x] 24.2 升级 `HikerIsolateRunner`、`HikerJsEngine`、`EngineNetworkBridge` 与 `hiker_js_shims.dart`，新增 `'http'` 原子同步宿主通道 (`httpFetchSync`) 并在 Android/iOS 端默认 100% 走纯 Dart `MobileSyncHttpTransport` 彻底摆脱 `/system/bin/curl` 与 SELinux 限制，同步升级 `RuleSubcommandImporter` 走 `HikerIsolateRunner` 避免导入子口令失效
- [x] 24.3 修复移动端持久化存储错用 `Directory.systemTemp` 问题：为 `EngineFileSystemBridge` 与 `HybridCookieBridge` 增加持久化根目录注入，在 `main.dart` 启动时通过 `path_provider` (`getApplicationSupportDirectory`) 提前装配并向下透传（兼容旧临时目录回读），同步加固 `AndroidManifest.xml` `<queries>` 与 `proguard-rules.pro`
- [x] 24.4 补充 `mobile_compatibility_test.dart` 专项单测（真实本地 HTTP Server + Isolate 零 `curl` 同步请求 + 持久化目录回读 + `redirect: false` / `toHex` / `withHeaders` / Set-Cookie 闭环），21 项回归测试 100% 绿灯，编译产出全新 Android Release APK (`build/app/outputs/flutter-apk/app-release.apk`, 31.5MB) 供移动端实机验证

## 任务 25: 根治 Android 真机小程序执行报错触发 QuickJS 栈溢出 SIGSEGV 闪退
- [x] 25.1 收紧 Android / 全平台 `QuickJsRuntime2` 栈安全阈值（Android `160 * 1024`、桌面 `256 * 1024`），确保在触及 Android `DartWorker` 原生 pthread 栈底 Guard Page 前由 QuickJS 优雅抛出 `InternalError: stack overflow` 而彻底杜绝 `SIGSEGV (SEGV_ACCERR)` 闪退
- [x] 25.2 加固 `HikerJsEngine.executeCode` 对语法错误 (`evalRet.isError`) 与 `stack overflow` 异常的即时友好错误卡片兜底（零 12 秒挂起），并加固 `HikerShimBridge` 避免 `httpRequest` 潜在自递归
- [x] 25.3 补充极端死递归 (`infiniteBoom`)、语法错误防卡死与 `preRule` 内 `require()`/`$.require()` 正常加载专项测试（6/6 绿灯），调整 `HikerModuleLoader.inject` 至 `executePreRule` 之前并加固 `require` 桩防重入锁，重编终极 Release APK (`31.5MB`) 并安装至真机 `24117RK2CC` 实测零报错、零闪退通过

## 任务 26: 多机型画面渲染兼容性加固 + 详情页无缝加载动效 + 视频首帧播放前加载动画
- [x] 26.1 多机型渲染画面兼容性加固：在 `AndroidManifest.xml` 显式关闭实验性 Impeller Vulkan (`EnableImpeller=false`) 统一使用全芯片稳定的 Skia OpenGL；在 `HikerEmbeddedWebview` 开启 `domStorageEnabled`/`databaseEnabled`/`useHybridComposition`/`thirdPartyCookiesEnabled`；`HikerIsolateRunner` IPC 目录优先使用应用持久数据目录防 `/cache` 异常；修复 `HomeRuleStateManager._handleEmptyItemsFallback` 在无缓存时遗漏置 `isLoading=false` 导致界面卡死或无渲染的缺陷
- [x] 26.2 首页进入详情/子页/搜索页彻底消除「占位无数据」闪现：为 `PageFrame` 新增 `isLoading` 与 `errorMessage` 状态，`HomeFrameRouter` 在推入/刷新栈帧时精确维护加载与错误态，`HomePortalView`、`DetailPage` 与 `SubpagePage` 统一呈现流畅的 `SpinKit` 加载动效（仅在加载完成且确实无数据时显示空态）
- [x] 26.3 视频播放器首帧画面加载动效升级：在 `PlayerPage` 追踪 `_hasFirstFrame`（联合 `controller.waitUntilFirstFrameRendered` + `width/position/playing` 多维信号），在 `PlayerViewportOverlay` 保持底层 `Video` 提前挂载渲染同时顶部覆盖带平滑淡出 (`AnimatedOpacity`) 的分阶段脉冲加载动效 (`PlayerStateViews.buildLoadingStage`)，确保视频真正出画面前绝不黑屏
- [x] 26.4 补充 `ux_loading_and_rendering_test.dart` 专项 Widget/单测，执行 `flutter analyze` 与测试回归 100% 绿灯，重编全新 Release APK 并安装至真机验证

## 任务 27: 移动端网络 IPv4/SNI 回退容错 + GBK/GB2312 自动解码 + 页内执行诊断日志面板
- [x] 27.1 引入纯 Dart `fast_gbk` 编解码库并抽取 `ResponseCharsetDecoder` (`lib/core/network/response_charset_decoder.dart`)，支持海阔 URL 显式字符集 (`;get;gbk`/`;get;gb2312`)、HTTP `Content-Type` `charset=`、HTML `<meta charset>` 探测及 UTF-8 无效字节自动回退 GBK 解码，同步赋能 `MobileSyncHttpTransport`、`AppHttpClient` 与 `TxtChapterParser`
- [x] 27.2 升级 `MobileSyncHttpTransport` 与 `HikerCleanedRequest`：解析并透传 URL 字符集段；实现三轨网络连接容错（默认网络 → 直连绕过失效系统代理 → 强制 IPv4 `connectionFactory` + 完整保留 TLS SNI 的 `SecureSocket.secure`，彻底破解 5G IPv6 黑洞超时）
- [x] 27.3 新增轻量 `RuleExecutionDiagnostics` 环形诊断日志服务与一键查看弹窗，接入 `MobileSyncHttpTransport`、`EngineSystemBridge`、`HikerIsolateRunner` 及首页空态/错误态页面（「诊断日志」+ 一键复制），便于真机无电脑现场秒级定位任意规则不出数据的原因
- [x] 27.4 补充 GBK 中文响应自动解码、URL `;get;gbk` 解析、IPv4 SNI 回退及诊断日志采集专项单测，验证 `flutter analyze` 0 issues 与全套测试绿灯后重编最新 Release APK 并推送远程分支

## 任务 28: 通用高可用网络调度解耦（DoH 防污染解析 + Happy Eyeballs 多 IP 并发竞速 + 严格超时预算）
- [x] 28.1 抽取通用 `ResilientDnsResolver` (`lib/core/network/resilient_dns_resolver.dart`)，支持直连纯 IP 公共 DoH（阿里 `223.5.5.5` / 腾讯 `1.12.12.12`）并发解析、自动过滤死节点/污染 IP 黑名单以及 5 分钟优选健康 IP 缓存
- [x] 28.2 抽取通用 `ResilientHttpConnector` (`lib/core/network/resilient_http_connector.dart`)，实现严格总超时预算守卫、系统代理智能探测去重（无代理跳过无效重复直连）、优选健康 IP 秒连与 DoH 多 IP 并发竞速建连（完整保留 TLS SNI 主机名）
- [x] 28.3 瘦身 `MobileSyncHttpTransport` 委托至 `ResilientHttpConnector`，并将优选健康 IP 能力同步赋能 `AppHttpClient`，彻底解决移动端运营商 DNS 污染/CDN 死节点缓存导致小程序超时无法进入的通病
- [x] 28.4 补充 `resilient_network_connector_test.dart` 专项单测，验证 `flutter analyze` 0 issues 与回归测试绿灯，编译最新 Release APK 并安装至真机 `24117RK2CC` 实测验证秒开！

## 任务 29: 根治 `input` 交互组件（验证码/搜索表单）提交无响应与 `onChange` 跨作用域写变量失效
- [x] 29.1 升级 `HikerActionParser` 与 `HikerActionDispatcher`：完整对齐海阔原生 `col_type: "input"` 契约，支持无 `js:` / `@lazyRule=` 前缀的直接 JS 表达式与多语句脚本求值（如 `'toast://...' + input`、`putMyVar('k', input); refreshPage();` 等），保护裸 JS 语句不被 `splitActionPipeline` 误切，支持直接协议 URL 中的 `**` 占位符替换，并放行具备 `detail_find_rule` 的 `hiker://empty##...` 二级跳转
- [x] 29.2 升级 `InteractiveInputTile`、`HikerIsolateRunner.enqueueVarWrite` 与页面调用链（`ColTypeResolver`、`HomePortalView`、`SubpagePage`、`DetailPage`、`SearchAppBar`）：透传 `ruleTitle` 同步双写裸键与规则命名空间键 `${ruleTitle}@${key}` 进内存缓存与 `_storageWrites` 串行队列（杜绝旧命名空间值遮蔽新验证码及 SQLite 写竞态），扩展 `onChange` 识别（含 `storage0.putMyVar`、`input.trim()`、多语句与自定义 JS 提交前补执行），遵循 `extra.titleVisible == false` 规范隐藏冗余内嵌提交按钮，修复清空按钮误触发表单提交及 `ActionScriptHandler` 重复刷新问题
- [x] 29.3 补充 `input_captcha_submission_test.dart` 专项单测/Widget 测试（覆盖裸 JS 表达式 `url`、多语句裸 JS 提交、`onChange` 覆写已存在命名空间旧验证码、`titleVisible: false` 按钮隐藏与 `hiker://empty##fypage` 路由），验证 `flutter analyze` 0 issues 与全套回归测试绿灯
- [x] 29.4 重编最新 Android Release APK 并安装至真机 `24117RK2CC`，提交并推送代码至远程分支

## 任务 31: 根治验证码验证通过后页面未即时刷新问题（`back(true)` 跨沙箱闭环 + `onBack` 视口退栈联动 + 变量全局排空同步）
- [x] 31.1 扩展 `HikerActionDispatcher.dispatchClick` 与 `ActionScriptHandler`：透传 `onBack: (bool refresh) => ...` 回调，并在 `engine.onBack` 触发时优先委托调用；在 `SubpagePage` MaterialPageRoute 路由 push 后监听 `then((didRefresh) => if (didRefresh == true) onRefresh())`，补全 `HikerNavKind.subpage` 返回刷新盲区
- [x] 31.2 增强 `HomeFrameRouter` 与 `HomeMediaHandler`：`onBack` 在 `pageStack.length > 1` 时退出当前栈帧并刷新上一层栈帧；在 `pageStack.length == 1`（单栈帧/栈底）且 `refresh == true` 时直接触发当前视口就地刷新（对齐海阔原生无页可退即刷新契约）
- [x] 31.3 增强变量跨沙箱即时同步与落库排空：`HikerIsolateRunner` 接收到 `variable` 变更时同步双写主 Isolate 的 `HikerStorageBridge` 内存缓存（含 `${rule.title}@$key` 与裸 `$key`）；在触发 `onRefresh()` 或退栈刷新前全局等待 `HikerIsolateRunner.drainStorageWrites()`，确保全新沙箱启动时读取到最新的持久化 Cookie 与凭据
- [x] 31.4 补充 `captcha_verification_refresh_test.dart` 自动化测试覆盖 `back(true)` 栈帧退栈刷新、栈底就地刷新、Cookie/变量跨沙箱 0ms 继承与 `SubpagePage` pop 刷新闭环
- [x] 31.5 运行 `flutter analyze` 与全套自动化回归测试确保 100% 绿灯，重新编译 Release APK 并安装至真机实测验证，提交并推送代码













