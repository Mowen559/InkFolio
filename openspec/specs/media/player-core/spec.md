# Media Player Core Capability

## Purpose
This capability defines the video playback engine, hardware accelerated decoding, M3U8 Master stream bitrate perception, control bar active keep-alive semantics, and offline playback autonomy.

## Requirements

### Requirement: Master Bitrate Perception and Top Quality Preference
The playback pipeline MUST parse multi-variant M3U8 Master playlists, evaluate physical `BANDWIDTH` attributes, and lock the highest available resolution as the primary default track.

#### Scenario: Multi-line Stream Resolution Parsing
- **WHEN** an M3U8 URL containing multiple stream variants is loaded
- **THEN** the player resolves all available resolution tracks, displays them in the quality selector, and automatically begins buffering from the track with maximum bitrate.

### Requirement: Control Bar Keep-Alive and Extended Residence
The player interface SHALL maintain on-screen controls for a minimum duration of 8 seconds before auto-dismissal, and MUST reset the countdown whenever user pointer interaction occurs.

#### Scenario: User Interaction During Control Bar Visibility
- **WHEN** user touches the control panel, scrubs the timeline, or taps a playback parameter button
- **THEN** the dismissal timer cancels and resets to 8 seconds, ensuring uninterrupted interaction.

### Requirement: Offline Playback Autonomy
The player MUST operate autonomously for local media files, Hiker video streams, and direct HTTP URLs without throwing unhandled telemetry or authentication errors when disconnected from the central server.

#### Scenario: Offline Playback Execution
- **WHEN** user plays a media item while offline or when the central backend microservices are unreachable
- **THEN** video playback initiates seamlessly and non-critical footprint telemetry degrades silently without showing error dialogs.

### Requirement: Protected Rule Media

The playback pipeline MUST resolve deferred video and audio links in the rule Isolate and pass the resolved media URL and its explicit request headers to the player. The rule's explicit Referer, User-Agent and Cookie apply to that media request. Protected image cache entries with different request headers MUST have separate cache keys.

#### Scenario: Play encrypted and protected HLS

- **WHEN** a rule returns a stream address with request headers
- **THEN** the player uses those headers to request the playlist, its encryption key and each segment required for playback.

#### Scenario: Advance an audiobook queue

- **WHEN** the user advances to a chapter whose address is a deferred rule action
- **THEN** the queue resolves that chapter and plays it with the headers returned for that chapter.

### Requirement: 海阔音视频分流

客户端 MUST 对点击直链、规则求值结果和浏览器嗅探结果使用同一套音视频分类。显式播放标记优先于扩展名和规则上下文。播放载荷 MUST 保留各线路 URL 和请求头。

#### Scenario: 播放同一音频的不同入口

- **WHEN** 用户分别通过直链、规则播放载荷或浏览器嗅探播放同一音频
- **THEN** 客户端打开音频播放器并使用该音频请求头。

#### Scenario: Resolve a selected video episode

- **WHEN** a video episode offers deferred rules, nested source lists or WebView media URLs
- **THEN** the player resolves the selected source with the episode position and detail URL, keeps each source's headers and tries available alternatives when resolution fails.
- **AND** a later episode selection owns the results of its own playback request.

### Requirement: Remote Accessible Player Settings
播放器 SHALL 允许仅用上下左右、确认和返回到达并操作所有当前可用设置，包括清晰度、倍速、比例、音轨字幕、弹幕、画面调节、跳片头尾、定时及同步；聚焦与生效状态 MUST 可独立辨认。

#### Scenario: 分类与选项双列
- **WHEN** TV 用户打开播放器设置
- **THEN** 首次聚焦播放分类，重复打开恢复上次分类与可用设置行；右键进入分类内记忆项，左键从普通选项返回分类；关闭按钮可用方向键到达，无能力的项目跳过并解释原因

#### Scenario: 选择当前生效项
- **WHEN** 用户打开清晰度、音轨或字幕等选项子层
- **THEN** 首焦显示当前生效项并定位可见；方向移动只移动焦点，确认才生效；返回不提交未确认选择

#### Scenario: 所有设置可达
- **WHEN** 用户遍历包含多行选项和长列表的设置域
- **THEN** 每个可用动作均可到达并激活，标题与容器不增加停顿；上下边界停住，底层视频控制栏始终不可达，关闭按钮与返回均能退出

### Requirement: Remote Setting Value Editing
播放器 MUST 提供可见的整行开关和遥控器步进数值调节，调节过程不劫持跨行导航，也不对底层播放产生无关指令。

#### Scenario: 开关与滑杆
- **WHEN** 用户在弹幕开关按确认，或在字号、透明度、亮度、跳片头尾时长和同步偏移行按左右
- **THEN** 开关仅翻转一次；数值按可见步长变化并限制在取值范围内；上下仍移动至相邻设置行，返回退出当前层；不同设置的步长和单位明确展示

#### Scenario: 单个动作与连续调节
- **WHEN** 遥控器生成长按重复事件
- **THEN** 数值调节允许受限速的连续步进；开关、提交、打开子层、关闭和返回在同一次物理按键期间只执行一次

#### Scenario: 结果未成功应用
- **WHEN** 清晰度或轨道切换失败，或当前播放会话已被替换
- **THEN** 保留有效焦点并显示失败反馈；选中标识反映实际生效值；旧会话不得向新播放器发命令

### Requirement: Exclusive Player Overlay Input
播放器 MUST 将最上层设置、选集或子弹层作为唯一遥控输入所有者，弹层存在时不自动隐藏其焦点，关闭后恢复原触发控件。

#### Scenario: 弹层持有方向键
- **WHEN** 设置或子弹层打开，用户按方向或确认
- **THEN** 视频快进快退、音量快捷操作和隐藏控制栏不响应同一事件；视频原播放或暂停状态不因焦点切换而改变

#### Scenario: 分层返回与控制栏计时
- **WHEN** 用户从子设置返回，再从设置返回视频
- **THEN** 每次独立返回仅退一层并恢复该层入口；控制栏在操作中持续可见，回到观影态后才恢复自动隐藏计时

#### Scenario: 桌面布局通过遥控器打开设置
- **WHEN** 用户在普通桌面布局通过方向导航与确认键打开播放或弹幕设置
- **THEN** 使用现有遥控可操作设置面板，保留桌面页面形态；鼠标打开继续使用原指针面板，输入方式不修改设备形态配置

### Requirement: 电视端遥控器双模控制与底栏焦点下沉导航
在 TV 电视与大屏环境下，播放器 MUST 严格区分“纯观影态（控制栏隐藏）”与“控制态（控制栏显示）”下的遥控器方向键行为。纯观影态下方向键用于快捷调节音量与快进快退；控制态下方向键 MUST 优先转交控制栏，支持在功能项间循环高亮寻焦并激活动作。

#### Scenario: 观影态快捷音量与快进快退
- **WHEN** 播放器处于全屏观影态且控制栏已隐藏，用户按遥控器上/下键或左/右键
- **THEN** 播放器调整音量或执行 10 秒跨度 Seek 并在屏幕居中显示微型 OSD 提示，不阻断视频播放画面。

#### Scenario: 控制态方向键下沉与功能按钮焦点切换
- **WHEN** 控制栏处于显示状态，用户按遥控器向下键
- **THEN** 播放器将遥控器焦点从主视频视口下沉至底栏功能按钮区，按左/右键在选集、倍速、清晰度、画面比例、弹幕开关之间平滑移动高亮光标，按 OK 键激活对应菜单或动作。

#### Scenario: 控制态进度条遥控器寻焦与双层导航
- **WHEN** 控制栏处于显示状态，用户在底栏按钮区按遥控器向上键
- **THEN** 播放器将焦点平滑上移至播放进度条并呈现聚焦高亮态（发光轮廓与加粗游标），按左/右键执行 10 秒步进进度调节并显示时间 OSD，按向下键焦点回落到底栏按钮组，按向上键收起控制栏回归观影态。

#### Scenario: 遥控器专属菜单键一键直达选集
- **WHEN** 用户在任意播放状态下按下遥控器菜单键（Menu / ≡）
- **THEN** 播放器立即弹出右侧剧集选集抽屉，并将焦点自动置于当前播放集数，支持遥控器上下左右选集与切换。

### Requirement: 全链路视频起播与断点对齐加载遮罩守卫
在媒体播放引擎（包括 Flutter 原生端与 Electron 桌面端）初始化或切换剧集时，播放器 MUST 维持前置加载等待遮罩（Loading Overlay），严禁因底层控制器异步 open/load 就绪而过早隐藏动画。加载遮罩 MUST 持续展示，直到底层首帧视频画面完成硬件解码渲染（`first-frame-rendered` 或 `width > 0 && position > 0`）且断点续播 Seek 对齐完成（若有），随后执行平滑淡出（250~300ms），消除未就绪时的黑屏与停滞跳变。

#### Scenario: 视频初次加载首帧未出时保持加载遮罩
- **WHEN** 播放器触发媒体初始化或加载新片源
- **THEN** 加载遮罩与动画持续呈现，直到实际首帧视频画面渲染且续播对齐就绪，在此之前禁止露出底层黑色空视口。

#### Scenario: 切换剧集与断点对齐过程平滑过渡
- **WHEN** 用户在选集列表切换下一集或从历史断点续播
- **THEN** 播放器立即重新激活前置加载遮罩，待切集完成、新媒体首帧解码且 Seek 完成就绪后，以平滑透明度渐变淡出，避免画面突兀闪黑。

### Requirement: 系统画中画准入守卫与任务移除清理
Android 端播放器 MUST 仅在视频已完成初始化、渲染出首帧、未处于解析/错误状态且正在播放时开启离开自动进入系统画中画（`autoPipOnLeave`）。当用户从最近任务删除应用任务时，客户端 MUST 立即关闭系统画中画小窗并释放媒体会话，不得残留悬浮小窗。

#### Scenario: 视频未彻底起播前强制返回桌面再回窗口
- **WHEN** 视频尚未渲染首帧、正在解析线路或已处于失败/暂停状态时，用户强制返回手机桌面后再回到应用窗口
- **THEN** 离开应用时不会误触发系统画中画小窗，回到应用窗口后可直接继续起播/重试或立即正常退出播放器

#### Scenario: 在最近任务删除墨海进程时清理小窗
- **WHEN** 应用处于系统画中画状态且用户返回桌面并在最近任务中划掉/删除墨海任务
- **THEN** 系统画中画小窗随任务移除立即关闭并释放底层会话，不再在桌面残留

### Requirement: 播放器未起播或失败态直接退出与状态同步
当播放器处于未渲染首帧或播放失败状态时，顶栏返回按钮与系统返回手势/按键 MUST 支持直接退出播放页（选集抽屉开启时先关闭抽屉），不得因控制栏状态或系统画中画状态不同步而阻塞退出；从系统画中画返回前台时 MUST 同步真实画中画状态并在需要时恢复播放。

#### Scenario: 系统画中画返回窗口或关闭小窗
- **WHEN** 用户点击展开系统画中画返回全屏窗口或点击系统小窗关闭按钮
- **THEN** 返回窗口时同步恢复交互控制栏与播放态（包括 3 秒内的起播阶段），关闭系统小窗时立即暂停播放

### Requirement: 播放器顶部栏线路切换入口
播放器控制栏 MUST 将当前线路/清晰度切换胶囊（如 `默认线路` 或解析出的多线路标签）置于顶部操作栏并在大屏与小屏模式下统一可见，底部控制栏不得重复渲染该入口。TV 遥控器方向键导航 MUST 可在顶部栏焦点链中正常聚焦并操作该线路切换按钮。

#### Scenario: 手机或桌面端在顶部栏查看与切换线路
- **WHEN** 播放器加载含有一条或多条候选线路（`_m3u8Tracks.isNotEmpty`）的媒体资源并显示控制栏
- **THEN** 顶部操作栏展示当前线路标签胶囊，底部控制栏不再出现该按钮；多线路点击可选择并切换目标线路，单线路点击给出当前线路提示。

### Requirement: 修饰符拼接 JSON 播放载荷的路由识别与歌词路径解析

`ScriptActionParser` MUST 准确区分“真实 JS 代码块/闭包”与“尾部拼接了海阔修饰符（如 `#isMusic=true#`、`#isVideo=true#`、`#noHistory#`、`;{...}`）的 JSON 播放载荷”，严禁将 JSON 播放载荷送入 QuickJS `eval` 执行。`PlaybackPayloadParser`、`ActionMediaParser` 与 `AudioService` MUST 正确解包此类载荷中的线路 URL、外层音视频分类标记、请求头以及 `hiker://files/` 本地歌词路径。

#### Scenario: 带 #isMusic=true# 后缀的 JSON 音频载荷不被误判为 JS 代码

- **WHEN** 条目 `url` 为 `{"urls":["https://example.com/song?k=1"],"lyric":"hiker://files/cache/lrc_1.lrc"}#isMusic=true#`
- **THEN** `HikerActionParser.parseScriptAction` 返回 `null`
- **AND** `HikerActionParser.parseNavigation` 将其识别为 `HikerNavKind.audio`
- **AND** `HikerActionParser.parsePlaybackPayload` 正确提取音轨地址 `https://example.com/song?k=1` 与 `lyric` 字段。

#### Scenario: 音频播放器读取 hiker://files/ 缓存歌词文件

- **WHEN** 音轨 `source.lyric` 为已写入沙箱缓存目录的 `hiker://files/cache/lrc_1.lrc`
- **THEN** `AudioService` 将其映射为真实物理文件并加载解析 LRC 歌词文本，而非将路径字符串作为歌词正文展示。

### Requirement: 播放足迹媒体类型分流与防过期直链回溯
播放足迹持久化（`hk_history`）MUST 记录 `media_type`、`source_url`（未求值的原始动作/规则地址）与 `extra_json` 上下文快照，并无损兼容存量历史记录。历史回溯 MUST 按媒体类型严格分流（音乐/听书进入音频播放器，视频进入视频播放器或影视详情页），且对网络流媒体 MUST 优先通过可重算的 `source_url` 或 `detail_url` 实时解析新鲜播放地址而非仅依赖已过期的临时直链；本地物理文件则直接起播。

#### Scenario: 从历史足迹回溯音乐条目
- **WHEN** 用户从「播放足迹」点击曾通过音乐小程序播放的歌曲记录（含仅存旧字段的历史记录或含 `@lazyRule=` 原始源地址的新记录）
- **THEN** 系统必须识别为音频并拉起音频播放器（`AudioService` / `/audio_stage`），绝不打开视频播放器；若存在可重算的 `source_url`，则在沙箱内实时重新求值出新鲜音频直链后再起播。

#### Scenario: 从历史足迹回溯网络视频剧集
- **WHEN** 用户从「播放足迹」点击包含有效 `detail_url` 与对应规则的网络影视记录
- **THEN** 系统优先打开 `/detail` 并透传上次观看的分集标题（`autoPlayEpisodeTitle`）与断点进度（`initialProgress`），实时刷新选集并重新解析新鲜播放地址自动续播，避免直接命中过期 CDN 直链。

### Requirement: 播放足迹条目突出剧集名称与集数信息
播放链路（详情页、主页子页、全屏播放器切集与小窗播放）写入 `hk_history` 时 MUST 准确分离并持久化剧集名称（`series_title`）与当前分集/集数（`episode_title`），切换剧集后不得残留旧集数后缀。足迹列表展示 MUST 将剧集名称与集数作为首要视觉信息（如主标题搭配独立集数胶囊），小程序来源名称作为次要弱化元信息展示，并对存量合并标题（如 `剧名 - 第12集`）自动拆解纠偏。

#### Scenario: 切集后在足迹列表查看影视记录
- **WHEN** 用户从影视详情页打开第 1 集后在播放器内切换到第 2 集并产生足迹
- **THEN** 足迹记录保存干净的剧集名与「第 2 集」分集标题，足迹列表首要展示剧集名与集数徽章，小程序名弱化为次要来源标签。

### Requirement: Playback Resume and History Recovery Closed-Loop
The media playback system SHALL preserve playback progress continuously across in-app picture-in-picture (PiP) transitions, episode list re-entries, and history navigation routes.

#### Scenario: Return to full player from mini window via episode list
- **GIVEN** an active in-app floating video session playing at position T (> 0 seconds)
- **WHEN** user navigates into the series detail page and taps the currently playing episode item
- **THEN** the client restores the existing active session without disposing of the underlying player or resetting the position to 0.

#### Scenario: Resume playback from history entries
- **GIVEN** a playback record stored in the local database with progress P (> 3 seconds)
- **WHEN** user taps the history item to navigate through the detail page into the player
- **THEN** the progress P is passed through the route arguments as `initialPosition` and applied to the player without zero-second overwrites.

### Requirement: Global Floating Audio Overlay and Lifecycle Resilience
The audio playback subsystem SHALL provide a global floating player bar rendered at the application root overlay, persisting across all routes and surviving app background-foreground lifecycle transitions.

#### Scenario: App returns from desktop while audio is active
- **GIVEN** an active audio track playing or paused in `AudioService`
- **WHEN** user leaves the app to the system desktop and returns to the app
- **THEN** the floating audio bar remains visible on top of the current screen with synchronized playback controls and progress.

### Requirement: Resume Playback Progress Guard
The playback engine and database repository MUST guard historical playback progress against premature zero-second or low-progress overwrite during startup, stream resolution, metadata buffering, and unaligned disposal.

#### Scenario: Guard Against Zero-Second and Premature Heartbeat Overwrite
- **WHEN** user resumes a media item with existing playback progress (e.g., 1800 seconds)
- **AND** the underlying engine reports initial position between 0 and 5 seconds while buffering or awaiting seek alignment
- **THEN** heartbeat history recording and teardown disposal MUST NOT overwrite the stored 1800 seconds progress with the premature engine position.

#### Scenario: Database-Level Same-Episode Progress Preservation
- **WHEN** incoming history progress for the same episode is significantly lower than existing database progress without an explicit reset flag
- **THEN** the database repository MUST preserve the existing high progress and ignore the regressional value.

#### Scenario: Episode-Isolated Variant Progress Query
- **WHEN** querying playback progress for a specific episode title
- **AND** the database contains history variants for the series but none matching the specified episode title
- **THEN** the query MUST return null and MUST NOT fall back to unrelated episode progress.
