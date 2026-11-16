# DeepCloud Client OpenSpec 规范驱动开发体系 (SDD)

> **核心原则**：规范先行 (Spec-First) 与代码极简 (Code Minimalism)。
>
> [!CAUTION]
> **开发铁律一：无规编码即违规 (No Spec Is Violation)**  
> 编写或修改任何业务逻辑、新特性、重构代码之前，**必须**具备已通过 `openspec validate` 校验的规范文档（`openspec/specs/` 主规格或 `openspec/changes/` 变更提案）。未立规范即写代码直接判定为**严重违规开发**，必须立即终止并回滚！
>
> [!TIP]
> **开发铁律二：极简代码行数红线 (Minimal Code Footprint)**  
> 追求极致精炼与高内聚，用最少代码达成最强健壮性：单个函数/方法原则上 ≤ 50 行，单个组件/页面/服务类原则上 ≤ 300 行。深度利用 Dart 3（Records, Patterns, Extension Methods）消除样板代码，坚决抵制过度工程与臃肿巨石类。
>
> 本项目已全面升级接入官方开源标准框架 **`@fission-ai/openspec`** (v1.15.0+)。

---

## 一、OpenSpec 工作流与指令集

```mermaid
flowchart LR
    A["1. 提案与规范设计<br/>/opsx-propose"] --> B["2. 方案审阅<br/>Human-in-the-Loop"]
    B --> C["3. 任务分步实施<br/>/opsx-apply"]
    C --> D["4. 规范校验与自测<br/>openspec validate"]
    D --> E["5. 归档进主规格库<br/>/opsx-archive"]
    E --> A
```

### 常用命令

| 动作 | 官方 CLI 指令 | 快捷指令 | 详细说明 |
| :--- | :--- | :--- | :--- |
| **发起新变更提案** | `openspec new change` | `/opsx-propose "需求或想法"` | 生成 proposal.md, design.md, specs, tasks.md 四件套 |
| **查看活跃变更** | `openspec list` | `/opsx-explore` | 列出当前正在进行中的 Change 提案 |
| **受控分步实施** | `openspec status` | `/opsx-apply` | 严格对照 tasks.md 编码，杜绝过度发挥 |
| **校验全量主规格** | `openspec validate --specs` | `openspec validate` | 自动化校验所有规格与语法契约完整性 |
| **归档完成变更** | `openspec archive <name>` | `/opsx-archive` | 将 Delta 规格合并汇入 `openspec/specs/` 主规格库 |
| **环境健康检查** | `openspec doctor` | `openspec doctor` | 检查 OpenSpec 根路径与解析健康度 |

---

## 二、客户端主规格库清单 (`openspec/specs/`)

| 规格路径 | 领域能力标识 | 核心契约与守卫范围 |
| :--- | :--- | :--- |
| `specs/client/adaptive-runtime` | 响应式自适应体系 | Compact/Medium/Expanded 断点计算、小屏幕/竖屏防溢出、TV 空间寻焦 |
| `specs/client/crossplatform-packaging` | 跨端打包与发布 | Android Release 混淆加密 (`--obfuscate`)、Windows x64 绿色独立免安装包 |
| `specs/media/player-core` | 播放器内核生命周期 | MPV 硬件加速解码、M3U8 Master 码率感知与最高画质置顶、操作栏 8 秒常驻保活 |
| `specs/media/danmaku-engine` | 实时弹幕引擎 | Weeblify 免鉴权镜像优先 + 官方签名通道热备、60fps 轨道式高帧率渲染 |
| `specs/engine/hiker-sandbox` | 海阔规则沙箱与网络 | QuickJS 微内核沙箱、Android 原生 `/system/bin/curl` 网络同步桥接、字符转义安全 |
| `specs/sync/webdav-and-lan` | 数据同步与多端互通 | WebDAV 远端备份与快照版本控制、局域网 P2P 免配对高速直连传输 |

---

## 三、架构红线与禁止事项

1. **RULE-SPEC-01（无规编码即违规）**：编写任何业务逻辑或修改前必须有 OpenSpec 规范并校验通过，无规编码严禁提交并强制阻断；
2. **RULE-CONCISE-01（极简代码行数红线）**：单个方法 ≤ 50 行，单个文件/组件 ≤ 300 行，拒绝上帝类、无效胶水包装与重复样板代码；
3. **RULE-ISO-01（常驻单例隔离）**：常驻组件严禁直接持有局部路由或易销毁的单例引用；
4. **RULE-GUARD-01（所有权感知守卫）**：未持有当前播放会话所有权的回调，严禁命令底层硬件驱动（如暂停/跳首/析构）；
5. **RULE-DIFF-01（硬件参数差量比对）**：底层硬件驱动参数（音量、渲染模式）必须做差量 Diff，禁止重复刷新导致音频爆音；
6. **RULE-NET-01（端云脱机自治）**：本地媒体、海阔视界媒体流严禁强制上报云端微服务；云端旁路遥测必须做静默降级（Silent Degradation）。
