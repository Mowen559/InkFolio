# 提案: 搜索页影视巨幕卡与详情水合主动准入门控 (gate-search-featured-hero-by-rule-and-item)

## 1. 为什么提出此变更 (Why)

当前客户端统一搜索页（`SearchPage` -> `SearchResultsBody` + `SearchTopHitHydrator` + `SearchFeaturedHeroCard`）无条件将任意规则返回的首条搜索结果渲染为暗底影视巨幕选集卡片，并尝试对非阅读/漫画规则执行异步详情水合：

1. **非影视/弹幕盒/工具类规则被强行影视化**：`SearchPage._ensureTopHitHydration` 对所有非空结果调用 `SearchTopHitHydrator.initialFromItem`，而 `initialFromItem` 必定返回非空 `SearchTopHitDetail`。对于 `dm盒子`（弹幕/综合盒子）、网盘、聚合菜单、工具类或输出 `text_*`/`icon_*` 列表的规则，`SearchResultsBody` 仍将第一条抽离渲染成带「3:4 海报框 + 立即播放/打开 + 查看详情 + 快捷入口」的 `SearchFeaturedHeroCard`，其余条目被塞入「更多相关结果」。
2. **误触发无效异步详情选集水合**：`SearchTopHitHydrator.isEligibleForEpisodeHydration` 仅排除了 `read`/`comic`/`novel`/`book`/`漫画`/`小说`/`听书`，未排除 `dm盒子`、弹幕、网盘、聚合、工具及非海报 `col_type` 条目，导致搜索时对这些条目继续拉取二级规则并跑 `EpisodeCluster` 选集聚类。
3. **`SearchResultsBody` 空英雄态漏项隐患**：当 `topHitDetail == null` 时，`SearchResultsBody` 仍执行 `items.sublist(1)` 并展示「更多相关结果」标题，会导致首条结果被丢弃。

## 2. 变更内容 (What Changes)

1. **新增搜索巨幕准入门控模块** [search_featured_hero_gate.dart](../../../lib/presentation/pages/search/search_featured_hero_gate.dart)：
   - 对非 `DeepApp` 的海阔规则采用「排除非影视/弹幕/盒子/网盘/聚合/工具规则 + 要求典型影视语义规则 + 首条条目为带有效封面与有效详情链接的海报卡片（`movie_*`/`pic_*`/`card_pic_*`/`icon_1_left_pic`）且标题非状态/引导提示」的双重主动准入；
   - 对 `DeepApp` 规则，排除无 `playlists`/`searchPreview` 的非媒体工具包（如 `toolkit-*`），保留既有结构化媒体/工作台预览契约。
2. **接入 `SearchTopHitHydrator` 与 `SearchPage`**：
   - 新增 `SearchTopHitHydrator.tryBuildFeaturedDetail`（保留 `initialFromItem` 既有非空签名向后兼容），并将 `isEligibleForEpisodeHydration` 统一收口到 `SearchFeaturedHeroGate`；
   - [search_page.dart](../../../lib/presentation/pages/search_page.dart) `_ensureTopHitHydration` 改为调用 `tryBuildFeaturedDetail`，不满足准入条件时 `_topHitDetail = null`，不触发异步二级水合。
3. **修复 `SearchResultsBody` 原生网格直出**：
   - [search_results_body.dart](../../../lib/presentation/pages/search/search_results_body.dart) 当 `topHitDetail == null` 时，不再切分 `items.sublist(1)` 与渲染「更多相关结果」标题，而是将全部 `items` 直接交由 `ColTypeResolver.buildFlowTiles` 按各自原始 `col_type` 原样排版渲染。
4. **保持详情页兼容与防回归测试**：
   - 保持 `AppSettings.isLikelyVideoOrAnimeRule` 既有行为不变（不破坏详情页 `dm盒子` 选集与防双播放器叠压测试），补充单元测试与 Widget 测试覆盖 `dm盒子`、纯文本/图标条目、`topHitDetail == null` 完整网格及正常影视规则巨幕卡恢复场景。

## 3. 验收标准 (Acceptance Criteria)

1. `openspec validate gate-search-featured-hero-by-rule-and-item --strict` 与 `openspec validate --specs` 通过；
2. `dm盒子`、弹幕/工具/网盘/聚合类规则或返回 `text_*`/`icon_*`/无封面的搜索结果，在 `SearchPage` / `SearchResultsBody` 中不展示 `SearchFeaturedHeroCard`、不展示「更多相关结果」、不触发 `_hydrateHikerRule`，全部结果按原始 `col_type` 完整渲染；
3. 标准影视规则返回带封面的影视卡片时仍正常渲染 `SearchFeaturedHeroCard` 并支持异步选集水合；
4. `flutter analyze`、`flutter test` 与主仓 `npm run check:file-size` 全部通过（严守 500 行文件红线）。
