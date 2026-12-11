# 提案: 移动端全端架构模块化解耦与大文件治理 (refactor-modular-architecture)

## 1. 为什么提出此变更 (Why)

随着海阔生态多端客户端能力（Android/TV/Desktop/鸿蒙/iOS）的不断演进，客户端内部逐渐堆积了数个超千行的“巨石类 (God Classes)”与大体积静态资产：
1. **代码单体化严重**：
   - `lib/core/engine/js_engine.dart` 达到 **6,726 行 (182 KB)**，杂糅了 QuickJS 底层运行时、网络代理、加密套件、DOM/XPath 选择器、海阔专有 DSL、多页面调度及变量 Cookie 桥；
   - `lib/presentation/pages/home_page.dart` 达 **3,091 行 (117 KB)**，同时管理页面栈路由、负一屏抽屉、多维分类筛选、下拉触底与条目分发；
   - `lib/presentation/components/col_type_resolver.dart` 达 **2,650 行 (105 KB)**，集中堆砌了数十种卡片的绘制细节与事件绑定。
2. **违背《AGENTS.md》极简行数铁律**：规范明确要求单个函数控制在 30~50 行、单个类/组件文件控制在 200~300 行以内；当前的巨石文件大幅增加了认知负荷与回归维护成本，且在多人协作与跨端移植时极易产生合并冲突；
3. **大文件与资源治理**：根目录包含未入 `.gitignore` 的二进制产物（`quickjs_c_bridge.dll` 661 KB），测试数据文件（`yunpan_dump.json` 592 KB），以及体积高达 2.32 MB 的 JS 垫片文件（`hiker-core-shim.bundle.js`），拖慢冷启动注入与包体积。

## 2. 变更内容 (What Changes)

1. **核心规则沙箱解耦 (`lib/core/engine/`)**：
   - 抽离 `HikerCryptoBridge`（加密解密、哈希运算）；
   - 抽离 `HikerDomBridge`（HTML/XPath 解析与元素选择器）；
   - 抽离 `HikerDslBuilder`（`$().rule`、`$().lazyRule`、URLBuilder 等链式语法构造）；
   - 抽离 `HikerStorageBridge`（`getMyVar`/`putMyVar`、Cookie 读写与 Native 管道通信）；
   - 将 `HikerJsEngine` 瘦身为统一轻量 Facade 门面（控制在 300 行以内）。
2. **主页与交互控制器解耦 (`lib/presentation/pages/home/`)**：
   - 抽离 `HomeNavigationStack`（PageFrame 栈帧与动画管理）；
   - 抽离 `HomeCategoryFilterBar`（一级分类与多维维度筛选器）；
   - 抽离 `HomeMinusOneDrawer`（负一屏快捷规则管理抽屉）；
   - `HomePage` 聚焦于顶层生命周期与网格视口组装。
3. **卡片族系渲染器分治 (`lib/presentation/components/col_types/`)**：
   - 按卡片功能拆分为 `ActionButtonGroup`、`MovieCardTile`、`InteractiveInputTile`、`TextLayoutTile`、`LayoutSpacingTile` 等高内聚子组件；
   - `ColTypeResolver` 仅保留 60 栅格布局换算与流体聚合算法。
4. **Git 仓库大文件清理与忽略机制**：
   - 彻底清除根目录 `.dll` 二进制文件与非必须的超大测试 dump JSON；
   - 完善 `.gitignore`，防止平台本地编译产生的动态库重新污染仓库。

## 3. 验收标准 (Acceptance Criteria)

1. **代码行数指标**：`js_engine.dart`、`home_page.dart`、`col_type_resolver.dart` 单文件行数均大幅下降至合理区间，拆分出的子类文件严格控制在 200~300 行以内；
2. **功能 100% 同构无损**：海阔视界全套规则执行、验证码过盾、多动作管道、视频流解析与 UI 动态更新行为与原有逻辑 100% 保持一致；
3. **测试门禁 100% 通过**：全量单元测试与端到端测试均绿色通过，零回归缺陷；
4. **规范校验**：执行 `openspec validate` 100% 校验通过。
