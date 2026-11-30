# Proposal: Harden Rule Load Resilience and Tombstone Sync

## Why
真实用户反馈在导入小程序口令/规则直链后虽然提示“导入成功”，但侧边栏、首页与规则管理页均无法展示新规则，且已有全部小程序数据在页面上同时变得不可见。经根因排查，问题源于以下三条耦合缺陷：
1. `RuleDao.getAllRules()` 对 Android SQLite `CursorWindow` 异常大小写硬编码匹配漏判，主循环缺少单行 `try/catch` 异常隔离，`HikerRule._fromPackage` 仅捕获 `FormatException`，导致只要任一规则损坏或触发游标分配异常，全表查询直接中断并被页面静默吞掉，致使全库小程序在页面上同时消失；
2. 当单条大型规则超过 Android `CursorWindow` 2MB 限制时，`getRuleById()` 整行 `SELECT *` 同样触发 `CursorWindow` 被跳过，表现为“写入成功且提示导入成功，但列表中找不到”；
3. `SyncTombstoneHelper.applyDeletes` 误把导出的墓碑记录主键 `id`（`hk_rules_<entityId>_<ts>`）优先当作 `entity_id` 套娃写入，造成 `hk_sync_tombstones` 指数级膨胀，且后台 WebDAV 拉取合并删除后未通知规则视图刷新。

## What Changes
- 新增轻量分段容错加载器 `RuleDaoResilientLoader`，在 `RuleDao.getAllRules()` 与 `getRuleById()` 中实现：
  - 主循环单行异常隔离（单行损坏绝不拖垮正常规则列表）；
  - 不区分大小写的游标异常识别（覆盖 `CursorWindow` / `Cursor window` / `Row too big` / `BlobTooBig`）；
  - 元数据先行 + 大字段按 `substr()` 分块读取机制，彻底绕开 Android 2MB `CursorWindow` 单行上限；
  - 记录跳过行诊断计数与错误摘要供 UI 提示。
- 加固 `HikerRule._fromPackage` 的 `source_json` 与动态字段解析防御，避免异常类型抛出 `TypeError`。
- 修复 `SyncTombstoneHelper.applyDeletes` 优先读取 `entity_id` 而非墓碑主键 `id`，并在读取历史污染数据时剥离嵌套 `hk_rules_..._<ts>` 前缀；在 `SyncManager.pullFromWebDav` 合流规则/快照变更后主动通过 `RuleImportService.changeNotifier.notifyRuleChanged()` 同步 UI。
- 优化 `HomePage` 与 `RulesManagerPage` 加载异常可观测性：加载失败或部分行降级跳过时给出非阻塞诊断提示，不再无声变空白。

## Non-Goals
- 不变更数据库表结构版本（无需改动 `hk_rules` / `hk_sync_tombstones` Schema）。
- 不内置任何第三方业务规则，严格维持客户端纯白盒测试器定位。
