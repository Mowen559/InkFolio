# Spec Delta

## MODIFIED Requirements

### Requirement: TV 10-Foot Spatial Navigation
The system MUST support full remote control navigation using Directional Pad (Up/Down/Left/Right/Select/Back) on TV and set-top box form factors.

#### Scenario: Remote D-Pad Navigation
- **WHEN** user presses D-Pad arrow keys on a TV profile
- **THEN** the focus frame highlights the logically adjacent actionable control, stops at directional boundaries, and scrolls only the nearest relevant list by the minimum amount needed to reveal an off-screen target.

## ADDED Requirements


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
