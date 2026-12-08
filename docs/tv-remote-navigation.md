# TV 遥控器导航与播放器设置

实施对应主仓与客户端的 OpenSpec 变更 `optimize-tv-remote-focus-navigation`。本说明面向后续组件开发；用户界面不展示这些实现细节。

- 浏览页使用 `TvNavigationScope`，方向键只在同一行与相邻行之间移动；无相邻项即停留。不要用 `nextFocus/previousFocus` 兜底方向键，也不要为普通导航使用取模循环。
- 一个动作只提供一个焦点。外层使用 `TvFocusable` 后，内部原生按钮禁用重复焦点。无动作的容器不请求焦点；禁用动作要展示原因并排除遍历。
- 首次进入、方向导航、触控、原位恢复分别处理。显式恢复使用 `TvFocusReveal.request(node, intent: TvFocusIntent.restore)`；普通跟焦仅最小滚动最近容器，不把已可见项目居中。
- Home 的 `TvFocusMemoryController` 由页面拥有；快照仅保存规则/页面 ID、条目 ID、子动作和位置。`TvFocusItem` 观察真实子焦点，包装容器本身不可聚焦。异步恢复受到 epoch、当前路由和用户新输入守卫约束。
- `TvLogicalRow` 用实际打包行索引连接 Sliver 懒加载内容，先构建相邻行再聚焦；短行保留原列意图，不跳到已构建的远端行。不要为寻焦一次性构建全部长列表。
- 负一屏从打开到关闭动画完成前独占焦点；背景 `ExcludeFocus`，首焦定位当前小程序，返回恢复入口；切换规则交给新规则自己的内容记忆。输入法优先处理编辑和首次返回。
- TV Hero 的舞台外壳和背景不聚焦，主动作与缩略图平级。缩略图方向移动不提交，确认切换内容；舞台子树聚焦、被遮挡或路由非当前时暂停轮播。鼠标点击和悬停保留直接操作语义。
- 播放器 TV 设置分为播放、声音与字幕、弹幕、画面、更多。分类上下移动、右进入选项；普通选项左回分类。数值行左右限幅步进、上下离行；选择子层确认提交、返回取消。关闭按钮始终可达。
- 设置使用当前播放会话守卫；切换清晰度等待异步结果，失败保留原生效标记和可操作焦点。设置/子层在场时播放器方向快捷键和自动隐藏计时暂停，退出后恢复原入口及计时。
- 方向和数值可接收受限速的重复事件；确认、开关、返回的重复事件不得再次激活。沿用 `TvRemoteKeyMapper`，不要覆盖系统 IME、中文组词和文本光标操作。

新增回归位于 `test/features/{tv_directional_boundary,tv_focus_reveal,tv_minus_one_focus,home_focus_restoration,tv_hero_navigation,player_settings_remote,tv_remote_flow}_test.dart`。既有输入法回归也在新的导航域内运行。框架测试覆盖 720p/1080p/4K、文字放大与减少动态效果；真实电视品牌遥控器、原生系统返回和 IME 必须另做真机验收。
