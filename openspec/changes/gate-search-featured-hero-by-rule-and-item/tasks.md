# 任务清单: 搜索页影视巨幕卡与详情水合主动准入门控

- [x] 1. 创建并校验 `gate-search-featured-hero-by-rule-and-item` OpenSpec 提案、增量规格与设计文档
- [x] 2. 新增 `lib/presentation/pages/search/search_featured_hero_gate.dart`，实现针对 `dm盒子`/弹幕/工具/网盘/聚合规则及非海报/无封面/提示条目的主动准入与水合守卫
- [x] 3. 更新 `SearchTopHitHydrator` 与 `SearchPage`，接入 `tryBuildFeaturedDetail` 与统一的 `isEligibleForEpisodeHydration` 门控
- [x] 4. 修复 `SearchResultsBody` 在 `topHitDetail == null` 时保留全部 `items`（含首条）直接走 `ColTypeResolver.buildFlowTiles` 原样渲染且隐藏「更多相关结果」
- [x] 5. 新增单元测试与 Widget 测试覆盖 `dm盒子` 与正常影视规则搜索渲染分流，执行 `flutter analyze`、`flutter test`、`openspec validate` 与 `npm run check:file-size`
- [x] 6. 同步登记 `docs/contracts/2026-11/ledger-2026-11-W5.md` 与根目录 `契约问题台账.md`
