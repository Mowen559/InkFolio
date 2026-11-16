---
name: "deepcloud-openspec"
description: >
  DeepCloud 官方 OpenSpec 规范驱动开发 (Spec-Driven Development, SDD) 核心 Skill。
  基于官方开源 @fission-ai/openspec 框架构建。当用户进行架构设计、新功能开发、核心模块重构、
  前后端接口变动，或排障自愈时激活。提供基于 Change 提案设计 (/opsx-propose)、
  受控开发实施 (/opsx-apply)、官方规范校验 (openspec validate) 与主库归档合并 (/opsx-archive) 的全生命周期工程闭环。
  触发关键词：OpenSpec、规范设计、opsx、契约校验、所有权隔离、状态机守卫、架构审计、减少AI漂移。
---

# DeepCloud 官方 OpenSpec 规范驱动开发 Skill

> **核心法则**：规范先行 (Spec-First) 与代码极简 (Code Minimalism)。
> 1. **无规编码即违规**：严禁在未完成 `openspec/changes/<change-name>/` 提案与任务分解前盲目编写代码。未具备 OpenSpec 规范直接写代码属于严重违规行为，必须立即阻断回滚！
> 2. **极简代码行数红线**：单函数 ≤ 50 行，单文件 ≤ 300 行。拒绝过度工程与样板冗余，追求最小行数与最大清晰度。
> 所有开发活动严格依托官方 `@fission-ai/openspec` 框架运转。

---

## 一、官方工作流映射与指令集

```mermaid
flowchart TD
    Step1["Stage 1: 提案与规范设计 (/opsx-propose)"] --> Step2["Stage 2: 人类确认 (Human-in-the-Loop)"]
    Step2 --> Step3["Stage 3: 受控分步实施 (/opsx-apply)"]
    Step3 --> Step4["Stage 4: 规范校验与自测 (openspec validate)"]
    Step4 --> Step5["Stage 5: 归档合并进主规格库 (/opsx-archive)"]
    Step5 --> Step1
```

### 1. Stage 1: 提案设计 (`/opsx-propose <idea>`)
- 在 `openspec/changes/<change-name>/` 下生成官方四件套：
  - `proposal.md`：声明 Why（业务动机）与 What（变更范围，明确 Non-Goals）；
  - `design.md`：架构设计、数据结构、决策理由与技术选型；
  - `specs/<capability>/spec.md`：用 `Requirement` + `Scenario` 语法编写验收标准；
  - `tasks.md`：拆解为具体可执行、单步可自测的 Checklist。

### 2. Stage 2: 人类确认 (Human-in-the-Loop)
- 开发者审阅变更范围与技术选型，确认无跨域越权或破坏性设计后批准执行。

### 3. Stage 3: 受控实施 (`/opsx-apply`)
- 严格对照 `tasks.md` 逐项编码，杜绝脱离规格的即兴发挥；
- **极简代码行数守卫**：
  - 单个函数/方法必须 ≤ 50 行，超过必须拆解抽取；
  - 单个类/组件/文件必须 ≤ 300 行，拒绝上帝类与巨石组件；
  - 充分利用现代化语言特性精简表达，消除无效抽象与样板代码；
- 遵循四大架构红线：
  - **RULE-ISO-01**：常驻组件严禁持有局部路由单例；
  - **RULE-GUARD-01**：上下文感知守卫，未持有所有权的回调严禁命令底层硬件；
  - **RULE-DIFF-01**：硬件驱动参数必须进行差量 Diff 比对；
  - **RULE-PIPE-01**：流媒体资源严禁被通用 Result 包装。

### 4. Stage 4: 契约自动化验证 (`openspec validate`)
- 运行官方校验指令：
  ```powershell
  openspec validate --specs
  ```
- 运行工程测试：`cargo test`、`node scripts/run_evals.cjs`，确保 100% 满分通过。

### 5. Stage 5: 归档与反哺 (`/opsx-archive`)
- 执行 `openspec archive <change-name>`，框架自动将该变更的 capability specs 汇入 `openspec/specs/` 主规格库；
- 同步在《契约问题台账.md》登记闭环记录。

---

## 二、官方 CLI 指令速查

| 动作 | 官方 CLI 指令 | IDE/Agent 快捷指令 |
|---|---|---|
| 发起新变更提案 | `openspec new change` | `/opsx-propose "需求或想法"` |
| 查看活跃变更 | `openspec list` | `/opsx-explore` |
| 实施当前变更 | `openspec status` | `/opsx-apply` |
| 校验所有主规格 | `openspec validate --specs` | `openspec validate` |
| 归档完成的变更 | `openspec archive <name>` | `/opsx-archive` |
| 检查环境健康度 | `openspec doctor` | `openspec doctor` |
