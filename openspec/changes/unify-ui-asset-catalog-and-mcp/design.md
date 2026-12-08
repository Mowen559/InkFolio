# Design

## Context

动机见 [提案](proposal.md)。只读核对发现：schema.js 声明 44 个节点，ui-kit-blocks.js 提供 9 类积木，STYLE_RECIPE_PRESETS 有 6 套；Web/Flutter 各维护 19 个同名海阔公共图标映射。sync-dsl-catalog 当前只生成积木/角色；Studio 的 PALETTE_GROUPS、RECIPE_OPTIONS 与这些源分开维护，后者遗漏 editorial 选项。

HostCapabilityCatalog 已支持 ui 关键词查找，尚无通用资产详情、参数或验证矩阵。BlockRef 有局部组合与外部模板入口；当前 getUiKitBlockTemplate 对未知 ID 退回首个海报，不能沿用为新目录精确查找。现有 provider 注册不等于全局外部 BlockRef 热加载已经接通。

相关约束：保留 #640/#642 单一事实源、#674 方向焦点与 #675 分层证据/安全保存；不改 core/theme-skin 正交主题契约。既有跨端目录 Node 基线 8/8 与 check:dsl-catalog 通过，见 research.md。CodeGraph/知识图谱工具本会话不可用，因此采用定向源码读取；rtk 不在 PATH，使用原生命令。

## Goals / Non-Goals

**Goals:**
- 共享包为可生成元数据的唯一来源；源码声明、实现、依赖就绪与验证结论分开。
- 作者在目录内完成选择、理解、样例预览和显式插入；MCP 与 Studio 使用同一 ID、参数及版本。
- 由已有节点组合的新组件/场景，可通过已安装工具包的显式导出加入目录，无需新增宿主代码。

**Non-Goals:**
- 不引入新的 UI 框架、故事书服务、云资产市场或自动素材下载。
- 不运行任意外部 React/Dart/JS 渲染代码，不新增原生控件 ABI，不承诺任意插件热更新。
- 不改既有 BlockRef 动态解析语义，不自动迁移已插入快照，不替作者联网试跑或发布。
- 不将所有 shadcn/Material 私有宿主控件暴露为 DSL 类型；只列基础依赖说明和可证实的规则接口。

## Decisions

### 1. 目录数据与渲染实现分层

新增共享目录模块，复用 schema.js、ui-kit-blocks.js 的对象生成索引，避免再写一份组件名/配方列表。额外元数据按组件类别拆小文件，包含：

| 字段 | 约定 |
|---|---|
| id / kind | component:MediaCard、block:poster-grid、icon:ic_play、recipe:editorial；kind 为 component/block/icon/recipe |
| catalogVersion / assetRevision | 生成期规范内容摘要，不使用运行时间；含启用的公开提供方贡献版本 |
| title / aliases / tags / description | 中文与原有英文名均可检索，category 用布局/海报/列表/表单等稳定分类 |
| source / scope | builtin 或 provider，提供方 ID/版本/来源路径；dsl/hiker/host，三种接口不混用 |
| parameters / schemaCoverage | 类型、默认值、必需性、说明、限制；complete/partial/unrecorded，完整性覆盖注册全部 44 个声明项，未知处显式留缺口 |
| variants / dataSlots / actions / dependencies | 从实际实现或导出取得，依赖缺失不自动新建网络管道 |
| examples | 按 v1/v2 与使用上下文登记最小示例；可验证示例才允许插入，未实现版本不给伪代码 |
| support / evidence | 实现、降级、输入方式与验证分别记录；未验证不默认 true |
| preview | runtime/illustration/screenshot/unavailable，样例数据及版本绑定 |

宿主基础库只作为来源信息，不纳入可插入 DSL 节点。参数描述缺失的组件可查询，界面显示未收录完整参数；不能显示“完整验证”。首批 9 个积木、6 套配方和 19 个公共图标具有可校验的完整适用参数说明；原子/业务组件按可用实际接口补齐。新增贡献的参数不允许外部 $ref、执行函数或任意代码型 schema。

扩展 sync-dsl-catalog 生成 Dart 资产元数据与公共图标名字/别名。渲染端仍保留各自的受控 IconData/Lucide 绑定，由测试确认共同规范 ID 全覆盖，不在运行时依字符串反射加载模块。构建期计算摘要，浏览器不依赖 Node crypto。

备选方案：额外手写 Flutter/Studio 目录容易再次漂移；全量反射原生组件无法得出准确使用约束，均不采用。

### 2. MCP 复用既有查询，列表与详情显式分开

扩展 list_host_capabilities(category="ui_assets") 的参数：assetKind、query、assetId、dslVersion、platform、inputMode、verifiedOnly、cursor、limit。platform 为 web/electron/flutter-windows/android，inputMode 为 pointer/keyboard/remote；TV 是输入与设备语境，不能用 desktop 模拟视口充当 Android。

- 列表默认 20 条、上限 50，关键词最多 200 字；排序固定为来源/类型/规范 ID，返回 summaries、catalogVersion、nextCursor、total、diagnostics，不默认塞全文模板。
- assetId 走精确详情，不混入列表分页或回退首项；可返回参数、示例、支持范围和来源。未知为 ASSET_NOT_FOUND，不支持版本为 ASSET_VERSION_UNSUPPORTED，非法参数为 INVALID_ARGS。
- 游标包含目录版本、过滤条件摘要与位置；目录变化为 ASSET_CURSOR_STALE，篡改/格式错误为 ASSET_CURSOR_INVALID。游标不含凭据，输入只做数据解析。
- 资产详情预算 64 KiB；超过时返回 ASSET_TOO_LARGE 及摘要，不能截断 ID、哈希、依赖/支持状态后声称完整详情。列表按预算缩页，首项仍超限就报错；不无限重试。
- verifiedOnly=false 不排除未验证项，但明确标签；true 只保留请求平台/输入方式具备通过证据的资产。未知平台不自动套用其他平台。
- category=ui/all 的既有字段、旧 ui_kit_* 的贡献安装语义不变。新目录在未安装 toolkit-ui-kit 时仍能查询内建项。

get_rule_dev_guide 增加 topic=ui_assets，新增 Resource deepcloud://docs/ui-asset-catalog。服务端 tools/list schema 与处理器同改，不新增服务或多套同义工具。

### 3. 分开实现、可用性与验证

每个版本记录 implementation=native/fallback/unsupported/unknown，fallback 指向实际已登记目标；availability=ready/missing_dependency/disabled，interaction 按 pointer/keyboard/remote 声明，verification=passed/failed/unverified。

evidence 包含 assetRevision、platform、inputMode、level、source、result；level 为 source/widget/native/manual-device。只有实际原生或设备证据能证明对应层级。既有测试可引用其文件及适用范围，不能因 Node/Flutter Widget 测试通过而自动填 Android TV passed。资产或依赖版本变化后旧证据保留历史说明，当前验证降回 unverified。

### 4. 动态扩展采用声明式贡献与版本快照

在已安装 DeepApp 包的 contributes.uiAssets 中显式声明组合资产，复用 ContributionRegistry 的安装/启用/升级/卸载生命周期。首期允许 block、composite 两种贡献，composite 在统一目录中归类 component。条目仅含参数、依赖、模板及中立样例；不能注册任意 native 类型或注入可执行渲染器。

提供方 ID 使用已安装包身份；规范资产 ID 为 provider:<providerId>:block:<localId> 或 provider:<providerId>:component:<localId>，局部 ID 禁止冒号，不能覆盖 builtin 或其他提供方。每提供方最多 64 项、256 KiB 导出，单项 64 KiB，总有效贡献最多 512 项；依赖深度最多 16、展开节点最多 512。超限/循环/缺依赖单独诊断，不拖垮内建目录；上限淘汰采用稳定顺序并明确受限来源。

目录读取只读取已解析的公开 manifest，不执行提供方管道来“探测组件”，不联网，也不扫描作者所有私有 components。已有私有组件仅在原 Studio 区域显示；作者显式制作/安装导出包之后才作为提供方资产共享到本机目录。

安装状态变化更新目录内容摘要，Studio 保留选择并提示版本变化；被卸载项取消新插入。首期导入采用复制已校验模板，或复制到 pkg.components 后使用既有 custom: 引用；返回来源/版本操作记录，嵌套 ID 重新分配，不依赖全局跨包 BlockRef 动态加载。旧草稿快照保留，不因提供方卸载失效或升级被覆写。未来按提供方在线链接更新、云端资产市场和新原生渲染器另行立项。

### 5. Studio 使用资产浏览器与局部真实预览

入口放现有画布组件栏，沿用应用主题和基础控件；[界面方案](ui-design.md) 定义布局与状态。浏览器包含分类/筛选、结果列表和详情，图标可切密集网格；详情主内容是样例预览，随后是参数、数据/动作、支持范围、示例。

预览复用 DeepPageRenderer，使用明确中立数据；动作默认拦截并记录说明，不自动联网、保存、播放或打开外部页面。这个预览只证明对应 Web 渲染，Flutter 原生预览继续走已有 MCP 发布/ACK 链路。示意图不标记 actual，版本不符的截图不充当当前验证；截图不是首期强制前置依赖。

新增组件按职责拆为浏览器、结果、详情/预览及状态 hook，入口避免继续扩张 StudioCanvasAndInspector。列表仅存元数据；显式加载详情。无结果、离线、未知字段、依赖缺失都具有可操作的提示。

### 6. 插入必须保留编辑目标和数据

操作捕获 appId、pageKey、selectedNodeId、编辑内容摘要及目录版本；异步返回后比对，变化则停止，不把旧操作写到新草稿。参数先按已记录 schema 校验；partial 只校验已知字段并提示覆盖范围，不声称完整。

插入只发生在选中且允许 children 的容器；未选中可选当前页合法根容器，根为叶节点时明确要求选择位置，禁止塞进不可用 children。BlockRef 示例仍可复制，目录插入根据已验证模式选择引用或快照；新节点和 itemTemplate/children 递归分配唯一 ID，检查依赖和协议。

配方应用展示 styleRecipe 的字段差异，仅覆盖明确字段，其余覆盖及元数据保留。图标提供已实现上下文示例，不把海阔 URI 随意赋给 DSL icon 参数。所有动作修改内存草稿，保存继续使用 #675 的基线与幂等流程。

## Acceptance Matrix

| 编号 | 可重复验收 |
|---|---|
| U01 | 44 个声明、9 类积木、6 套配方与公共图标均有稳定条目，声明不冒充实现 |
| U02 | 规范 ID/中文/旧别名命中同项，不同类型同名不冲突 |
| U03 | 不存在 ID 明确失败，不返回首个海报 |
| U04 | 参数类型/枚举/必需数据及 coverage 可定位，缺口不冒充完整 |
| U05 | v1/v2 示例分别验证，不支持版本不生成替代成功 |
| U06 | 公共图标双端映射一致，旧 URI 继续可用 |
| U07 | 6 配方可发现；比较不改主题，应用仅改约定字段 |
| U08 | native/fallback/unsupported/unknown 可辨，降级不认证原组件 |
| U09 | 平台/remote 条件与 verifiedOnly 不把未验项提升为通过 |
| U10 | 分页排序稳定、过滤绑定、过期与伪造游标可诊断 |
| U11 | 搜索/页数/详情预算有效且身份状态不丢失 |
| U12 | 未安装组件工具包仍可读内建目录，零写库与无外网 |
| U13 | 新旧 schema、工具、Resource/BlockRef 兼容 |
| U14 | 预览实际/示意/截图来源明确，渲染异常和过期图不报通过 |
| U15 | 重复插入、嵌套模板节点唯一，绑定/管道/元数据保留 |
| U16 | 叶节点目标与缺少依赖拒绝，失败无部分变更 |
| U17 | 切应用/页面/等待时编辑使旧操作失效，冲突不覆盖 |
| U18 | 私有组件不被全局目录自动枚举或上传 |
| U19 | 键盘搜索/选择/关闭恢复焦点；窄窗/大字/减少动态效果可用 |
| U20 | 目录选择→组合→校验→预览在 Web 和可用 Flutter 宿主复验，证据分层 |
| U21 | 安装/启用声明式新场景无需编译即可查询并导入 |
| U22 | 提供方更新/禁用/卸载刷新目录，旧快照不被改写 |
| U23 | 提供方命名冲突/循环/缺依赖/超限不影响内建合法项 |
| U24 | 未支持原生类型或外部执行代码拒绝，不将登记当可渲染 |

## Risks / Trade-offs

- [元数据维护再次漂移] → 生成单源、组件/配方/图标一致性门禁，缺口显式记录。
- [目录列出范围大于可用能力] → 分离声明、实现、依赖与证据；过滤不强行认证。
- [现有未知积木兜底误导] → 新目录独立严格查找，保留旧 API 行为避免隐式破坏。
- [第三方声明不可信或资产膨胀] → 只读已装包、声明式限制、命名空间与预算；禁用/卸载即时生效。
- [把提供方发现误作动态加载引擎] → 首期快照导入，未具备渲染器明确需要宿主升级。
- [全项目 TypeScript 已有错误] → 保留全量检查日志，必要时初始源码对照并单独报告定向结果，不以 baseline 名义跳过新增错误。

## Migration Plan

1. 实施前在客户端同步同名 delta，核对既有未归档变更并跑两仓主规格。
2. 落地共享数据/生成与一致性检查，接入公开声明式贡献；不改变已安装包默认行为。
3. 扩展 MCP 参数与资料；原类别与贡献工具保持兼容，未升级服务由 Studio 明确显示目录功能不可用。
4. 接入 Studio 浏览器/安全插入，复用实际渲染与 #675 的验证回执，不自动保存。
5. 跑 U01–U24 与相关既有回归，记录实际宿主范围、更新所属周台账和根索引。

回滚仅撤下新目录入口/贡献元数据消费；保留规则与已导入快照、原编辑器和旧工具，不回写或批量清空用户组件。归档及发布另行进行。
