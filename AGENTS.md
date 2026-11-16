# DeepCloud 客户端 (deepcloud-client) AI 开发规范

> 本文件由 AI 辅助开发工具（Antigravity / Cursor / Claude Code / Codex）自动加载。
> 官方 OpenSpec 规范体系详见：[openspec/README.md](./openspec/README.md)

---

## 〇、架构遵循铁律

### 0.1 铁律一：前置 OpenSpec 规范驱动与无规编码即违规红线 (Strict Spec-First Iron Rule)

> [!CAUTION]
> **先规范，后代码 (Spec-First Imperative) —— 无规编码即违规！**
> 1. **前置契约必须完备**：在编写或修改任何端侧业务逻辑代码、新增功能特性、调整 UI 组件布局、改动播放/网络核心前，**必须且强制**在 `openspec/` 体系下具备规范的 OpenSpec 文档：
>    - 常驻核心能力必须在 `openspec/specs/<domain>/<capability>/spec.md` 下具备不可篡改的能力契约；
>    - 新功能迭代或需求改动必须通过 `/opsx-propose` 在 `openspec/changes/<change-name>/` 下生成完备的 `proposal.md`、`design.md`、`specs/` 和 `tasks.md` 四件套并获得确认。
> 2. **违规判定与执行阻断**：严禁“边写边想”或“先写代码后补文档”。任何未建立对应 OpenSpec 规范文档就擅自编写代码的行为，**一律定性为严重违规开发**（Code Without Spec Is Strict Violation）。AI Agent 或开发者一旦发现缺少对应 OpenSpec 规范，**必须立即终止编码行为**，先创建并校验规范后方可继续。
> 3. **门禁校验硬约束**：编写代码前后必须执行 `openspec validate --specs`，确保 100% 校验通过无报错，未通过校验的契约不得用于指导编码。

### 0.2 铁律二：极简代码行数与高内聚设计红线 (Minimal Code Footprint & Extreme Conciseness)

> [!TIP]
> **行数极简主义 (Code Minimalism) —— 少写一行代码，少一分缺陷风险！**
> 1. **行数硬性阈值约束**：
>    - **单个函数 / 方法**：原则上严格控制在 **30 ~ 50 行** 以内。凡超过 50 行的方法必须按单一职责拆分（抽取纯函数、拆解私有辅助子方法或提炼状态逻辑）。
>    - **单个类 / 组件 / 页面文件**：原则上严格控制在 **200 ~ 300 行** 以内。绝对禁止千行“上帝类 (God Class)”或巨石组件（Monolithic Widget）；Widget 超过 300 行必须拆解原子子组件或抽取 Controller / ViewModel。
> 2. **消除样板代码与降维表达**：
>    - 深度利用 Dart 3 现代化语法特性（Records, Patterns, Switch 表达式, Extension Methods, 级联操作符 `..`），用精炼语法替代传统样板代码。
>    - 坚决消除过度工程与无效包装：禁止为了设计模式而编写无业务价值的胶水透传代码。
> 3. **坚持 DRY 与复用现有资产**：
>    - 严禁 Copy-Paste 重复逻辑或重复造轮子。
>    - 严禁提交被注释掉的无用废弃代码、未使用的包导入与开发调试残留，保持客户端代码库极致纯净。

---

## 一、技术栈速查（端侧）

| 领域 | 技术选型 | 说明 |
|---|---|---|
| 语言 | Dart 3.10+ | 启用空安全、模式匹配与 Records |
| 跨平台框架 | Flutter 3.38+ | Android 14+ / Windows x64 / HarmonyOS |
| 播放内核 | MPV (media_kit / flutter_mpv) | 原生硬解加速、WASAPI/AudioTrack 硬件时钟同步 |
| 脚本沙箱 | QuickJS C 微内核 | 原生 C Bridge、纯内存作用域隔离 |
| 网络同步 | Android curl 同步桥接 / http 客户端 | 规避平台安全限制与转义损耗 |
| 规范驱动 | @fission-ai/openspec 1.15+ | 统一端侧契约与生命周期演进 |

---

## 二、端侧四大核心架构红线

1. **RULE-ISO-01（常驻单例隔离）**：常驻组件严禁直接持有局部路由或易销毁的上下文引用；
2. **RULE-GUARD-01（所有权感知守卫）**：未持有当前播放会话所有权的回调，严禁命令底层硬件驱动；
3. **RULE-DIFF-01（硬件参数差量比对）**：底层硬件驱动参数（音量、渲染模式）必须做差量 Diff，禁止重复刷新导致音频爆音；
4. **RULE-NET-01（端云脱机自治）**：本地媒体、海阔视界媒体流严禁强制上报云端微服务；云端旁路遥测必须做静默降级（Silent Degradation）。
