# 任务清单: 修复规则直链口令导入高可用拉取与诊断透传

- [x] 1. 创建并校验 `fix-rule-url-import-resilience` OpenSpec 提案、设计与增量规格
- [x] 2. 加固 `ResilientHttpConnector.send`，避免轨道 1 失败误杀所有同源 DoH IPv4 候选
- [x] 3. 升级 `AppHttpClient`：新增 `fetchTextDetailed`，修复空响应 `break` 跳过回退，接入 `ResilientHttpConnector` 与字符集解码兜底，提取可读网络故障摘要
- [x] 4. 更新 `RuleTextResolver`：`home_rule_url` 与纯 HTTP 直链改用 `fetchTextDetailed` 并透传具体失败诊断，补充 `@visibleForTesting` 注入点
- [x] 5. 新增单元测试覆盖 `rule://<Base64(￥home_rule_url￥...)>` 成功导入、空响应/失败回退与诊断透传，并执行 `dart analyze`、`flutter test`、`npm run check:file-size` 与 `openspec validate`
- [x] 6. 同步登记 `docs/contracts/2026-11/ledger-2026-11-W5.md` 与根目录 `契约问题台账.md`
