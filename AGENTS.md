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

### 0.2 铁律二：极简代码行数与防巨石文件硬性治理红线 (Minimal Code Footprint & Anti-Monolith Ratchet)

> [!TIP]
> **行数极简主义 (Code Minimalism) —— 少写一行代码，少一分缺陷风险！**
> 1. **分级行数阈值与硬阻断红线**：
>    - **单个函数 / 方法**：原则上控制在 **30 ~ 50 行** 以内，超过 50 行必须拆分为单一职责的纯函数或私有子方法。
>    - **新建 Dart 源码文件**：理想上限 **200 ~ 300 行**；**硬阻断红线 `500` 行**（`deepcloud-client/lib/` 纳入主仓 `npm run check:file-size` 与 CI 门禁监控，禁止新增或回弹 > 500 行的非生成文件）。
> 2. **标准拆解范式与排除边界**：
>    - **Database / 存储层**：`AppDatabase` 仅保留并发调度（`runWithDb`）、自愈与 DAO 门面，Schema 迁移与各领域 CRUD 必须独立拆分为专用 DAO / Migrator 文件。
>    - **Pages / 复杂页面**：顶层页面（`*_page.dart`）保持在 ≤ 450 行作为状态声明与装配骨架；交互、网络/流协调与弹层按同目录子 Widget/Controller 或 `part` 切片拆解。
>    - **排除文件**：`*.g.dart`、`*.freezed.dart`、`*.mocks.dart`、测试文件 `*_test.dart` 及 `assets/shims/*.bundle.js` 由工具链生成，禁止手动拆分。
> 3. **消除样板代码与 DRY**：
>    - 深度利用 Dart 3 现代化语法特性（Records, Patterns, Switch 表达式, Extension Methods, 级联操作符 `..`），禁止无业务价值的胶水透传、Copy-Paste 重复逻辑与废弃注释残留。

### 0.3 铁律三：端侧缺陷/契约台账双写与防回归测试铁律

> [!IMPORTANT]
> **端侧修改必溯历史台账、必补回归测试、必录闭环记录：**
> 1. 修改 WebView 容器、播放器、QuickJS/Python 沙箱、网络/Cookie 桥接或 DSL 引擎前，先检索主仓 [../契约问题台账.md](../契约问题台账.md) 与近期 `../docs/contracts/` 分卷中对应模块的历史问题与防御条件，严禁在拆分文件或重构时误删平台兼容守卫。
> 2. 完成跨端协议对齐或典型缺陷修复后，必须按主仓铁律五同步追加至 `../docs/contracts/YYYY-MM/ledger-YYYY-MM-W{1..5}.md` 与 [../契约问题台账.md](../契约问题台账.md)。
> 3. 禁止只改业务代码不跑或删改已有测试；每次改动后必须执行改动文件的 `flutter analyze` 与关联 `flutter test` 通过。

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

---

## 三、CI 版本号与签名一致性规范

1. **禁止随意提高 `+` 号前版本号**：日常修复、补丁或小版本自构建时，**保持 `pubspec.yaml` 中 `+` 号前的语义化版本（如 `1.1.0`）不变**，仅递增 `+` 号后的构建号（如 `1.1.0+8038` → `1.1.0+8039`）。只有正式里程碑发版才调整 `+` 号前版本。
2. **正式签名与小版本自构建隔离**：Android 覆盖安装严格校验 APK 签名证书。官方 Release 强制使用仓库 Secrets 中的统一正式 Keystore（`REQUIRE_RELEASE_SIGNING=true`）；个人 Fork/本地自构建若无正式 Keystore，请使用独立测试包名（如 `applicationIdSuffix ".dev"`）或统一复用同一份自签 `debug.keystore`，避免与正式包签名冲突。
3. **RULE-DIFF-01（硬件参数差量比对）**：底层硬件驱动参数（音量、渲染模式）必须做差量 Diff，禁止重复刷新导致音频爆音；
4. **RULE-NET-01（端云脱机自治）**：本地媒体、海阔视界媒体流严禁强制上报云端微服务；云端旁路遥测必须做静默降级（Silent Degradation）。
