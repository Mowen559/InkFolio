# Design: Rule Load Resilience & Tombstone Sync Hardening

## Architecture Decisions

### 1. RuleDao 容错加载与 Android 2MB CursorWindow 分块绕行
- 将容错加载职责拆入独立文件 `lib/core/database/rule_dao_resilient_loader.dart`（控制单文件 ≤ 200 行，维持 `rule_dao.dart` ≤ 500 行）。
- **异常判定统一化**：`isCursorWindowOrRowTooBigError(Object e)` 统一转小写检查 `cursorwindow`、`cursor window`、`row too big`、`blobtoobig`、`sqlite_toobig`。
- **单行隔离**：正常批查询 `db.query('hk_rules', orderBy: 'create_time DESC')` 成功返回行集后，逐行在 `try/catch` 中执行 `HikerRule.fromMap` + `_normalizeAndCacheRule`，单行失败记录诊断后继续加载后续规则，绝不全军覆没。
- **元数据 + 大字段分块读取**：当批量查询或单行 `getRuleById` 命中游标溢出时：
  1. 先读取轻量标量列（`id, title, author, version, url, col_type, type, class_name, class_url, search_url, icon, rule_group, ua, create_time`）；
  2. 对 7 个可能超长 TEXT 列（`find_rule, search_find, detail_find_rule, sdetail_find_rule, preRule, pages, source_json`），逐列先查 `length(col)`：若 ≤ 512KB 直接单列查询；若 > 512KB 则按每片 512,000 字符循环调用 SQLite `substr(col, offset, length)` 拼接完整文本（SQLite `substr` 为 1-based）。
  3. 仅当某行自身仍无法还原时记入跳过计数并继续。

### 2. HikerRule 反序列化防御
- `HikerRule._fromPackage` 对 `source_json` 解码使用 `catch (_)` 替代仅捕获 `FormatException`，对 `pages` `jsonEncode` 异常也做兜底转换，保证单行字段脏值不会抛出 `TypeError` 阻断加载。

### 3. 墓碑主键修正与防套娃去重
- `SyncTombstoneHelper.applyDeletes` 改为优先读取 `del['entity_id']`，仅当缺失时再回退 `del['id']`。
- 补充 `_normalizeTombstoneEntityId` 清洗：若历史脏数据中的 `entity_id` 呈现 `hk_rules_<inner>_<13位时间戳>`，剥离误套娃前缀还原真实 ID（保留无前缀正常 ID，包括形如 `rule_123` 的合法 ID）。
- 写墓碑时采用确定性主键 `hk_rules_${entityId}`（或按 `(table_name, entity_id)` 去重覆盖），并补充清理已存在嵌套脏墓碑的辅助方法供加载/导出自愈。

### 4. SyncManager 后台拉取 UI 联动与页面诊断提示
- `SyncManager.pullFromWebDav` 在成功合流且涉及规则或快照更新时通知 `RuleImportService.changeNotifier.notifyRuleChanged()`。
- `RuleDao` 维护最近一次 `getAllRules()` 的诊断摘要（`lastLoadWarning`），`HomePage` 与 `RulesManagerPage` 在 `getAllRules()` 失败或存在跳过行时通过 `SnackBar` / 错误态显式提示，避免静默白板。
