# rules/ui-asset-catalog Specification

## Purpose
为规则作者与 MCP 提供统一、可追溯的 UI 资产发现和复用契约，覆盖组件、场景积木、样式配方与公共图标。作者能够依据真实参数、协议版本和平台交互证据选择资产，在不改写正式规则与既有运行时语义的前提下组合、预览和验证草稿，减少猜写、不兼容组合和未经实测的完成声明。

## Requirements

### Requirement: Stable and scoped UI asset identities

资产目录 SHALL 为组件、场景积木、公共图标和样式配方提供带类型命名空间的稳定 ID、目录版本、中文名称、别名、用途和来源。目录 MUST 区分规则可用资产与宿主框架能力，不能把代码声明视作已实现或已验证。

#### Scenario: 不同类型拥有相似名称
- **WHEN** 组件与积木共享相似名称或别名
- **THEN** 查询返回不同稳定 ID 和使用上下文，精确详情不会混淆或重命名既有规则节点

#### Scenario: 组件仅有声明
- **WHEN** 内置 schema 中声明了组件而缺少对应渲染实现或证据
- **THEN** 目录仍可列出该资产，但实现状态明确为 unknown/unsupported，不标记可用或通过

### Requirement: Parameter and example contracts

可复用资产 SHALL 提供适用协议版本的参数说明、类型、默认值、变体、数据槽和最小示例。参数覆盖程度 MUST 显式区分 complete/partial/unrecorded；缺乏依据不得虚构 schema，示例 MUST 标明需要绑定的数据和动作依赖。

#### Scenario: 海报积木提供可编辑参数
- **WHEN** 作者获取海报网格详情
- **THEN** 能看到列数、间距、数据字段、跳转目标等实际适用参数和对应版本示例，必需数据不被假定已存在

#### Scenario: 参数或版本缺少依据
- **WHEN** 某参数未核实或所选 DSL 版本没有可验证示例
- **THEN** 详情标记覆盖缺口或版本不支持，禁止声称完整校验或生成其他版本冒充成功

### Requirement: Public icon reuse and context mapping

公共图标 SHALL 提供规范 ID、中文及既有别名、已实现的使用方式和双端映射。目录 MUST 区分海阔图片 URI、DSL 参数与宿主组件；未知图标不得在目录中静默替换为其他图标。

#### Scenario: 查询播放图标
- **WHEN** 作者以“播放”或现有公共别名查询
- **THEN** 获得规范 ID、真实图标预览、可用上下文及映射，示例使用该上下文已支持的表示方式

#### Scenario: 使用未登记图标
- **WHEN** 精确请求不存在的图标 ID
- **THEN** 返回 ASSET_NOT_FOUND，现有渲染器的历史兜底行为不被当作查询命中

### Requirement: Reusable style recipes without global mutations

样式资产 SHALL 描述已有配方的实际配置、组件变体、适用范围和覆盖关系。浏览预览 MUST 局部隔离，应用配方 MUST 由作者显式触发且仅修改约定草稿样式字段，不能改动全局主题、数据管道或正式规则库。

#### Scenario: 预览样式配方
- **WHEN** 作者在组件目录比较两套配方
- **THEN** 同一中立内容以各自配方展示，编辑器主题和当前规则内容保持原值

#### Scenario: 应用所选配方
- **WHEN** 作者显式应用配方到草稿
- **THEN** 显示待修改字段并仅应用约定样式字段，保留用户的数据、动作和无关元数据

### Requirement: Evidence separated from platform implementation

资产 SHALL 分别报告协议版本、平台实现、降级目标、输入方式和验证证据。验证记录 MUST 标明来源、运行模式及适用资产版本；未实测保留 unverified，合成预览与键盘测试不能认证 Android 遥控器或媒体解码。

#### Scenario: 桌面超集组件有移动降级
- **WHEN** 作者查询移动平台上的桌面超集组件
- **THEN** 详情明确原组件限制和已登记降级目标，不把降级渲染当作原组件原生支持

#### Scenario: 只具备桌面证据
- **WHEN** 某资产只有桌面渲染或框架按键测试
- **THEN** Android TV、实体遥控器和原生解码仍显示未验证，不推导为已通过

### Requirement: Searchable and bounded MCP asset discovery

既有能力查询 SHALL 提供 UI 资产列表及精确详情，支持中文/别名、资产类型、DSL 版本、目标平台与输入方式筛选。结果 MUST 有稳定排序、目录版本、有限分页和体积预算；未知精确 ID、非法参数及失效游标返回机器可读错误。

#### Scenario: 搜索适合遥控器的海报资产
- **WHEN** 作者按关键词、平台和 remote 输入筛选
- **THEN** 返回匹配资产及其交互实现/验证状态；仅在请求 verifiedOnly 时排除缺少相应验证的项目

#### Scenario: 分页期间目录变化
- **WHEN** 作者携带旧目录版本或其他过滤条件生成的游标查询下一页
- **THEN** 明确报告游标失效并指引重新查询，不混用两版结果或产生静默漏项

#### Scenario: 结果或参数超出预算
- **WHEN** 请求超过规定条数、文本长度或详情体积预算
- **THEN** 明确拒绝非法请求，合法结果分页或标记截断；关键身份与支持状态不丢失，不无界展开全文

### Requirement: Exact lookup and provider independence

内建目录查询 MUST 不依赖安装通用组件库小程序，且不得写入规则库、联网拉取业务素材或自动安装提供方。精确查询不存在资产 MUST 返回错误，不能返回首个模板充当命中。

#### Scenario: 未安装通用组件库
- **WHEN** 客户端没有安装 toolkit-ui-kit
- **THEN** 仍能通过宿主能力查询读取内建资产详情，旧贡献工具的是否可用仍按真实安装状态报告

#### Scenario: 未知积木名称
- **WHEN** 新资产详情接口收到未知积木 ID
- **THEN** 返回 ASSET_NOT_FOUND，正式库无写入，不沿用旧模板读取中的默认海报兜底

### Requirement: Runtime-backed previews with clear provenance

资产浏览器 SHALL 使用现有渲染能力展示中立样例，明确区分实际宿主预览、示意图、缓存截图与不可预览。截图或渲染状态 MUST 绑定资产版本、主题及视口；过期或渲染失败不得显示当前版本预览通过。

#### Scenario: 预览实际组件
- **WHEN** 作者打开可预览资产详情
- **THEN** 能查看适用版本和视口的运行时样例、空数据状态与来源，不自动执行样例里的网络、写入或播放动作

#### Scenario: 预览失败或截图已过期
- **WHEN** 渲染抛错或截图版本不符
- **THEN** 显示失败或历史截图提示，保留参数与复制入口，不将缓存图冒充当前实际渲染

### Requirement: Explicit draft insertion and preservation

目录插入或应用操作 MUST 显式触发，仅修改当前内存草稿约定位置；插入前检查协议、目标容器及依赖，保持节点 ID 唯一并保留绑定和无关字段。异步返回不得覆盖作者等待期间的新编辑，失败不得留下部分变更。

#### Scenario: 重复插入同一积木
- **WHEN** 作者将同一积木连续插入两次
- **THEN** 两份节点及嵌套模板 ID 均唯一，原有节点和管道保持不变，无正式保存

#### Scenario: 选择资产后目标草稿变化
- **WHEN** 加载详情或预览期间作者切换规则、页面或继续编辑
- **THEN** 旧操作不写入新目标；显式重试前保留当前草稿并提示重新选择位置

#### Scenario: 组件依赖未满足
- **WHEN** 作者选择需要列表数据或目标页面但草稿缺少依赖的资产
- **THEN** 明确显示待绑定字段，禁止隐式重建页面/管道或悄悄覆盖已有状态

### Requirement: Compatible authoring tools and private assets

现有能力类别、uiBlocks、工具名、资源 URI、BlockRef 和私有组件复用 SHALL 保持兼容。新目录与指南 MUST 使用同一来源；私有组件和用户规则不得因打开目录而上传、公开索引或纳入全局内建目录。

#### Scenario: 旧调用方读取组件库
- **WHEN** 旧客户端请求 category=ui 或已安装提供方的旧积木工具
- **THEN** 保留既有返回结构、安装约束和引用语义，新目录能力为显式增量

#### Scenario: 浏览器中存在私有组件
- **WHEN** Studio 同时显示内建目录与作者的私有组件
- **THEN** 两者来源明确，私有内容保持原存储边界，不通过内建目录 MCP 自动暴露

### Requirement: Catalog-first authoring and reproducible acceptance

指南 SHALL 引导作者先查目录及详情再组合草稿，继续复用既有校验、试跑、预览和安全保存流程。交付 MUST 分别验收共享数据、MCP、Studio 和实际宿主，记录覆盖缺口，不能以目录声明或静态示例代替运行证据。

#### Scenario: 作者从目录完成规则修订
- **WHEN** 作者检索海报积木并将匹配版本的示例组合到草稿
- **THEN** 参数与引用可追溯，随后校验和预览结果绑定该草稿版本；目录检索本身不产生规则已通过或已保存结论

#### Scenario: 真机或平台不可用
- **WHEN** 验收环境缺少 Android TV 或其他目标宿主
- **THEN** 自动化与桌面证据分别记录，缺少的平台保持未验证，不补造认证标记

### Requirement: Dynamic declarative asset contributions

已安装并启用的提供方 SHALL 能显式导出由现有组件组合的声明式资产，目录按来源命名空间和版本动态刷新。导出 MUST 校验依赖、递归和预算；不能覆盖内建资产、自动公开私有组件或注入宿主不支持的执行代码。已插入的版本快照不随提供方升级自动重写。

#### Scenario: 安装新的场景工具包
- **WHEN** 作者显式安装并启用导出合法组合资产的工具包
- **THEN** 无需重编译宿主即可在目录检索该来源的新资产，选择后可按已支持的模板格式导入草稿

#### Scenario: 提供方升级或卸载
- **WHEN** 已登记提供方版本更新、禁用或卸载
- **THEN** 目录版本与可发现资产及时刷新，旧游标失效，草稿中已复制的合法快照保持不变，新引用操作报告当前可用状态

#### Scenario: 组合依赖循环或名称冲突
- **WHEN** 提供方声明递归组合、缺失依赖或试图覆盖其他来源的 ID
- **THEN** 拒绝相应贡献并给出依赖或身份诊断，既有合法资产不受影响

#### Scenario: 登记全新原生控件
- **WHEN** 资产要求宿主尚未提供的原生渲染器、任意 React/Dart 执行或远程代码加载
- **THEN** 明确显示需要宿主/受支持插件升级，不能仅凭登记成功标记可渲染，也不执行这些代码
