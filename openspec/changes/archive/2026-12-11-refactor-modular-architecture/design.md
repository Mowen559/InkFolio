# 架构设计: 移动端全端架构模块化解耦与大文件治理 (design.md)

## 1. 架构目标与分层重构

本重构遵循《AGENTS.md》极简行数与高内聚设计红线，采用 **门面模式 (Facade Pattern)** 与 **单一职责原则 (SRP)**，将单体上帝类彻底拆解为职责明确的子模块，保证对外公共 API 完全兼容无感知。

```mermaid
graph TD
    subgraph UI Presentation Layer
        HP[HomePage 编排中枢] --> HNS[HomeNavigationStack 导航栈]
        HP --> HCF[HomeCategoryFilterBar 分类筛选]
        HP --> HMD[HomeMinusOneDrawer 负一屏抽屉]
        HP --> CTR[ColTypeResolver 布局分发器]
        CTR --> ABG[ActionButtonGroup 按钮流]
        CTR --> MCT[MovieCardTile 海报卡片]
        CTR --> IIT[InteractiveInputTile 输入表单]
        CTR --> TLT[TextLayoutTile 文本排版]
    end

    subgraph Core Engine Layer
        HJE[HikerJsEngine 门面 Facade] --> QKB[QuickJsKernelBridge 运行时]
        HJE --> HDB[HikerDomBridge DOM与XPath]
        HJE --> HCB[HikerCryptoBridge 加密解密]
        HJE --> HSB[HikerStorageBridge 变量与Cookie]
        HJE --> HDSL[HikerDslBuilder 链式DSL语法]
    end

    HP --> HJE
```

---

## 2. 核心模块详细设计

### 2.1 规则引擎层 (`lib/core/engine/`)

- **`HikerJsEngine` (Facade)**：
  - 核心职责：对外统一提供 `initSandbox()`、`executeHome()`、`executeCode()`、`getSubPage()` 等稳定 API；
  - 内部协同：协调调度底层 QuickJS 运行时实例与各个专用 Bridge；
  - 行数约束：从 6,700+ 行削减至约 250~350 行。
- **`HikerCryptoBridge`**：
  - 独立封装：MD5、SHA1/256、Base64、AES-CBC/ECB、RSA 签名解密；
  - 注入机制：通过 JS Native 函数绑定注入全局 `crypto`、`base64` 与加解密辅助函数。
- **`HikerDomBridge`**：
  - 独立封装：`pdfh`、`pdfa`、`pd`、`xpath`、`xpathArray` 原生 HTML/XML DOM 解析器；
  - 依赖关系：组合 `HikerHtmlParser`，专注于 DOM 节点提取与清洗。
- **`HikerStorageBridge`**：
  - 独立封装：`getMyVar`、`putMyVar`、`clearMyVar`、`getCookie`、`setCookie`；
  - 双写协议：保证内存单例 `_globalVarCache` 与 SQLite 异步持久化双通道一致性。
- **`HikerDslBuilder`**：
  - 独立封装：海阔原生 URL DSL 构造器（`$().rule`、`$().lazyRule`、`$().toString()`、`select://`、`input://`）。

### 2.2 视图展示与组件层 (`lib/presentation/`)

- **`ColTypeResolver`**：
  - 纯粹作为 60 栅格尺寸换算与流体聚合算法分发器；
  - 卡片组件抽离至 `lib/presentation/components/col_types/`。
- **`HomePage`**：
  - 抽离 `_pageStack` 导航管理，保持首屏编排逻辑极致清爽。

---

## 3. 兼容性与防劣化策略

1. **零外部破坏性改动**：所有公共类签名、构造方法入参、返回值均保持 100% 兼容，现有上层页面无需修改调用方式；
2. **测试先行保底**：重构每一步均即时运行 `flutter test`，断言现有测试套件持续通过。
