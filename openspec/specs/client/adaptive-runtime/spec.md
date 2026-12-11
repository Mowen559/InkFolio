# Adaptive Runtime Capability

## Purpose
This capability governs device profile resolution, responsive breakpoint calculation (Compact, Medium, Expanded), mobile touch gesture handling with anti-overflow protections, and TV D-Pad directional navigation with centered auto-scroll.

## Requirements

### Requirement: Responsive Breakpoint Resolution
The system SHALL evaluate screen dimensions and orientation dynamically, mapping viewport parameters to discrete profile buckets: Compact (<600dp), Medium (600-840dp), and Expanded (>840dp).

#### Scenario: Viewport Resizing and Rotation
- **WHEN** the application window is resized or device orientation flips between portrait and landscape
- **THEN** layout controllers MUST recompute grid column spans and toggle compact UI modes within a single render frame.

### Requirement: Mobile Small Screen Anti-Overflow
The system MUST prevent RenderFlex overflows on narrow screens (<600dp) by collapsing secondary top actions into modal sheets and replacing rigid expanded spacers with adaptive space-between layouts.

#### Scenario: Video Playback in Portrait Mode
- **WHEN** user plays a video on a mobile device in portrait mode (width < 600dp)
- **THEN** the top navigation bar displays back button, elastic title, cast button, danmaku switch, and a more settings button without exceeding viewport bounds.

### Requirement: TV 10-Foot Spatial Navigation
The system MUST support full remote control navigation using Directional Pad (Up/Down/Left/Right/Select/Back) on TV and set-top box form factors.

#### Scenario: Remote D-Pad Navigation
- **WHEN** user presses D-Pad arrow keys on a TV profile
- **THEN** the focus frame highlights the logically adjacent actionable control, stops at directional boundaries, and scrolls only the nearest relevant list by the minimum amount needed to reveal an off-screen target.

### Requirement: Bounded Directional Navigation
系统 SHALL 按可见内容的逻辑区域与行列关系移动焦点；方向边界无相邻目标时 MUST 保持当前焦点与滚动位置，不得循环到对边或使用全页顺序遍历兜底。

#### Scenario: 顶部与底部停留
- **WHEN** 用户在页面或模态域的最上项按上，或最下项按下，包括持续长按
- **THEN** 焦点和滚动位置保持稳定，不跳到对端，也不进入域外控件

#### Scenario: 横向边界与不完整末行
- **WHEN** 用户在一行的首尾按向外方向，或从完整行向不完整末行移动
- **THEN** 无显式相邻区域时在首尾停留；垂直移动落到目标行中最接近原列且可用的项目，不跨过目标行

#### Scenario: 分区与懒加载
- **WHEN** 用户在顶栏、筛选行、大海报、缩略图或内容行之间移动，且相邻逻辑条目尚未构建
- **THEN** 系统按明确的相邻区域导航；尚未构建时先显示或加载相邻条目，准备期间保持有效焦点，不跳过未构建区域到远端节点

### Requirement: Modal Focus Ownership
系统 MUST 在负一屏、弹窗和抽屉打开及关闭过渡期间把焦点与导航键交给当前最上层交互域；背景控件、隐藏控件、遮罩和纯装饰不得获得焦点。

#### Scenario: 负一屏打开与关闭
- **WHEN** 用户从主页入口打开负一屏，随后按返回或激活关闭按钮
- **THEN** 打开后聚焦当前小程序，必要时展开其分组并显示该条目；关闭后恢复打开前入口和主页面滚动位置；当前小程序不存在时使用首个可用项，无小程序时使用导入入口

#### Scenario: 未提交选择和子弹层
- **WHEN** 用户只移动负一屏焦点，或在最上层弹层按一次返回
- **THEN** 移动焦点不切换小程序；返回只关闭当前层，焦点恢复其触发控件，不关闭底层页面；同一次按键的重复事件不继续关闭第二层

#### Scenario: 输入法优先级
- **WHEN** 当前域输入框正在显示输入法或有组词，用户输入方向或返回
- **THEN** 输入法保有编辑控制权；首次返回仅收起输入法并保留输入框焦点，后续独立返回才关闭当前域

### Requirement: Contextual Focus Restoration
系统 SHALL 按小程序、页面与稳定条目标识保存浏览焦点及滚动位置，并在原上下文恢复；异步内容变化 MUST NOT 覆盖用户已选择的新焦点。

#### Scenario: 返回与切换小程序
- **WHEN** 用户从详情返回列表、关闭负一屏，或确认切换到曾浏览的小程序
- **THEN** 原上下文恢复原条目及其可见位置；从未浏览的小程序使用顶部首个可用内容；各小程序的记忆互不污染

#### Scenario: 原条目删除或重排
- **WHEN** 原条目消失、重排或禁用
- **THEN** 优先按稳定标识恢复；不存在时选原区域同位置最近的可用项，再选区域入口；全部为空时聚焦可见的刷新或导入动作，不跳到页面末尾

#### Scenario: 延迟回调与用户先操作
- **WHEN** 旧页面、旧规则或旧动画的回调到达，或等待恢复期间用户已移动焦点
- **THEN** 回调不再请求焦点，不滚动当前页面，不访问已销毁对象

### Requirement: Semantic Poster Focus
系统 SHALL 让单动作海报仅提供一个可激活焦点，多动作大舞台的主按钮与缩略图提供平级焦点；海报背景和文案不参与导航，焦点样式 MUST 对比清晰且不被裁切。

#### Scenario: 大舞台进入与退出
- **WHEN** 用户从上一区域进入大舞台，再从主按钮向下移动
- **THEN** 首焦落到可见主动作，下一步进入当前缩略图，再向下进入紧邻内容行；反向导航返回对应行记忆，无重复容器停顿

#### Scenario: 自动轮播与异步图片
- **WHEN** 大舞台内任意控件聚焦、其上存在弹层，或海报图片异步完成加载
- **THEN** 自动轮播暂停，主动作所指向的内容和条目布局稳定；焦点离开整个大舞台且无遮挡后才恢复轮播计时

#### Scenario: 手动切换边界
- **WHEN** 用户用左右键在缩略图首尾继续向外移动
- **THEN** 首尾停留；只有明确标注的轮播切换动作可以循环，不得把手动焦点导航隐式变成循环轮播

#### Scenario: 桌面沉浸布局使用遥控器
- **WHEN** Windows 桌面或普通大屏布局接收方向键，页面同时显示覆盖顶栏、左侧频道、播放主动作与右下缩略图
- **THEN** 主动作、频道和缩略图提供独立焦点；跨区进入大舞台使用主动作或反向缩略图入口，方向移动不隐式切片，任一内部焦点存在时暂停轮播，不要求切换 TV 外观

### Requirement: Minimal Reveal Scrolling
系统 SHALL 只在方向导航使目标超出当前可用视口时进行最小必要滚动；普通获焦、点击和原位恢复 MUST NOT 强制居中。

#### Scenario: 可见目标与浮层返回
- **WHEN** 目标已在安全视口内，或用户关闭弹层恢复原控件
- **THEN** 视口保持位置；确需显示离屏恢复项时只滚动其所属列表，固定顶栏和其它滚动区域保持不动

#### Scenario: 连续按键与超高海报
- **WHEN** 用户连续按方向键，或目标海报高于可用视口
- **THEN** 焦点沿相邻项目推进并取消过时滚动；超高海报以可操作按钮作为显示锚点，不来回居中震荡

#### Scenario: 嵌套缩略图向上返回避开悬浮顶栏
- **WHEN** TV 用户从下方内容返回横向缩略图，再向上聚焦海报主动作，页面顶部有叠盖固定工具栏
- **THEN** 跟焦同时处理目标所需的最近横向与纵向视口，主动作及焦点框完整显示在顶栏下方；已安全可见时不额外滚动，不将外层页面留在被遮挡的位置

### Requirement: Unambiguous Focus and Activation
系统 MUST 为每个可用动作提供唯一且持续可见的焦点反馈，并区分正在聚焦与已经生效；确认键每次独立按下只触发一次动作，禁用动作不可激活。

#### Scenario: 选中态与焦点态同时存在
- **WHEN** 已生效选项与当前焦点位于不同控件
- **THEN** 已生效选项保留勾选或文字标识，当前焦点展示独立高对比轮廓；移动焦点不隐式改变选项

#### Scenario: 输入设备兼容
- **WHEN** 用户切换遥控器、键盘、鼠标或触摸输入
- **THEN** 遥控器统一确认和返回键映射继续生效；鼠标和触摸保留原点击与拖动语义，不触发全页跟焦滚动

### Requirement: TV 端首焦锚定与系统软键盘退出失焦自愈
在 TV 电视端 10-Foot 遥控器交互环境下，视口页面 MUST 在数据流加载完成后显式将初始焦点锚定在顶部有效控件，且在系统输入法软键盘（IME）收起或取消输入时，系统 MUST 自动将全局焦点回落至有效可用节点，杜绝光标丢失死锁。

#### Scenario: 源首页初始焦点居顶锚定
- **WHEN** 用户进入某个规则源首页且内容加载渲染完成
- **THEN** 页面将 TV 初始高亮焦点锚定在顶部搜索框或首个分类/卡片，用户按向下键自顶向下自然浏览，绝不倒挂在网格底部。

#### Scenario: 软键盘收起后焦点自动回落
- **WHEN** 用户在电视搜索框按 OK 唤出软键盘输入，随后按遥控器返回键退出键盘或取消搜索
- **THEN** 焦点守卫自动捕获失焦事件并将焦点重新请求并定位至搜索框外层或当前活跃卡片，确保用户按方向键时光标依然正常高亮移动。

#### Scenario: 已聚焦输入框重新唤起输入法
- **WHEN** TV 模式下 TextField 或 TextFormField 已有焦点，但系统键盘已隐藏，用户按 Select、Enter、数字键盘 Enter 或手柄 A
- **THEN** 客户端 MUST 通过当前 EditableTextState.requestKeyboard 连接并显示系统输入法，不得提前提交表单，长按重复事件不得重复触发，空格仍保留文本输入语义。

#### Scenario: 输入连接关闭后的导航恢复边界
- **WHEN** 系统输入法关闭连接使焦点退回输入框所属 FocusScope
- **THEN** 客户端 MUST 仅在 TV 模式、输入框仍挂载且路由仍为当前路由、没有其它有效控件持有焦点时恢复输入焦点，并消费键盘令牌以避免自动重开键盘；不得跨路由或跨 FocusScope 抢焦点。

#### Scenario: 编辑与方向导航互不劫持
- **WHEN** TV 用户正在显示的系统键盘或中文组词中编辑文本，或在文本内部移动光标、调整选区
- **THEN** 客户端 MUST 保留编辑操作；键盘关闭且不处于组词时，上下方向键可移至相邻控件，左右方向键仅在折叠光标位于文本边界或文本为空时离开输入框，隐藏的提交按钮不得成为焦点目标。

#### Scenario: 返回键关闭键盘后正常退出弹窗
- **WHEN** 用户第一次按返回键关闭编辑，随后再次按返回键，或系统已通过 IME 自身返回流程关闭键盘
- **THEN** 客户端 MUST 保留可导航焦点，并允许后续返回正常传播以关闭当前弹窗或路由，不得无限吞掉返回键或重新弹出键盘。

#### Scenario: 搜索胶囊按钮焦点与跨品牌遥控器确认一致
- **WHEN** TV 用户在搜索输入、搜索按钮、范围切换按钮间使用左右键并按确认键
- **THEN** 搜索与范围按钮 MUST 独立停靠且各执行对应回调，搜索按钮左键可回到输入框；TvFocusable MUST 统一使用 TvRemoteKeyMapper 的确认与菜单键映射，重复确认不得多次执行，祖先自定义按键处理器不得劫持子控件事件。

### Requirement: 视口二级栈帧平滑加载态与空态语义隔离
在视口内多级页面（In-Viewport PageFrame）路由与流式渲染中，系统 MUST 在栈帧初始化与异步数据返回前全程维持加载状态动画，严禁在中间态闪现暂无数据占位图；且二级页面的空状态 MUST 与全局主页空状态语义隔离。

#### Scenario: 二级详情与子页面异步加载态守卫
- **WHEN** 用户点击影视条目进入二级详情页（detail）或子页面（subpage）
- **THEN** 页面在条目数据真正解析渲染完成前全程展示专属加载动画（“正在加载详情内容与选集...”），杜绝任何“暂无数据”空占位的瞬时闪烁。

#### Scenario: 二级栈帧空状态语义净化
- **WHEN** 二级详情或子页面加载完成且确定未返回有效条目
- **THEN** 页面仅展示针对该条目的轻量空状态提示（“暂无选集或播放源”），严禁展示“当前小程序未返回分类、从市场安装规则”等主页级导流文案。
