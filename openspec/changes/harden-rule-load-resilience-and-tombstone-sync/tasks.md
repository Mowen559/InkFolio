## Tasks

- [x] 1.1 创建 OpenSpec 变更四件套并校验通过
- [x] 2.1 新增 `lib/core/database/rule_dao_resilient_loader.dart`，实现不区分大小写的 CursorWindow/RowTooBig 检测、单行异常隔离、元数据先行 + `substr` 分块大字段读取
- [x] 2.2 更新 `lib/core/database/rule_dao.dart` 接入 `RuleDaoResilientLoader`，并暴露加载诊断警告 (`lastLoadWarning`)
- [x] 2.3 加固 `lib/domain/models/rule.dart` 中 `HikerRule._fromPackage` 的 `source_json`/`pages` 异常容错
- [x] 3.1 修复 `lib/core/database/sync_tombstone_helper.dart` 优先取 `entity_id` 并防套娃自增
- [x] 3.2 更新 `lib/core/sync/sync_manager.dart` 在 `pullFromWebDav` 合并后触发规则列表刷新通知
- [x] 4.1 增强 `lib/presentation/pages/home/home_actions_part.dart` 与 `lib/presentation/pages/rules_manager_page.dart` 的规则加载错误可观测性
- [x] 5.1 新增持久化单元测试覆盖单行坏数据隔离、分块加载、`Cursor window` 小写异常恢复与墓碑防套娃
- [x] 5.2 运行 `flutter test`、`flutter analyze`、`npm run check:file-size` 与 `openspec validate` 全部通过，并同步登记 `docs/contracts/2026-11/ledger-2026-11-W5.md` 与根目录 `契约问题台账.md`
