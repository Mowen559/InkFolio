# 设计文档: 搜索页影视巨幕卡与详情水合主动准入门控

## 1. 架构与判断链路

```text
SearchPage._ensureTopHitHydration(displayItems)
  │
  ▼
SearchTopHitHydrator.tryBuildFeaturedDetail(item: top, rule: parentRule)
  │
  ▼
SearchFeaturedHeroGate.shouldRenderAsFeaturedHero(rule, item)
  ├── rule.isDeepApp:
  │     ├── item.extra['deepAppItem'] 为 Map 且 (含 playlists / searchPreview / 有效 cover 且非 toolkit 无媒体条目) -> 准入
  │     └── 否则 -> 返回 null（原样网格渲染）
  │
  └── HikerRule (非 DeepApp):
        ├── 1. 规则黑名单优先拦截: AppSettings.isExplicitNonVideoRule(rule)
        │      || type 命中 tool/all/danmaku/dm/read/novel/comic/music/audio/live/pan/netdisk
        │      || title/group 命中 dm盒子/弹幕/danmaku/网盘/云盘/聚合/聚阅/工具/书架/小说/漫画/听书/音乐/直播
        │      -> 返回 false
        ├── 2. 规则白名单要求: AppSettings.isLikelyVideoOrAnimeRule(rule) == true -> 否则返回 false
        ├── 3. 条目视图类型守卫: item.colType 属于海报/影视卡系 (movie_*/pic_*/card_pic_*/icon_1_left_pic)
        │      且排除 text_*/icon_2..5/avatar/input/rich_text/long_text/flex_button/scroll_button/x5_webview_single
        ├── 4. 封面与标题/URL守卫: 具备有效图片 URL (非空、非 hiker://images/ 内置图标占位)，
        │      标题非状态/交互提示文本，URL 非 empty/toast/search/js-only/refreshPage
        └── 全部满足 -> 返回 true -> 构造 SearchTopHitDetail 并按需异步水合
```

## 2. `SearchResultsBody` 双态渲染逻辑

- 当 `topHitDetail != null`：
  - 渲染 `SearchFeaturedHeroCard(detail: topHitDetail!)`；
  - `gridItems = items.length > 1 ? items.sublist(1) : const <RuleItem>[]`；
  - 若 `gridItems.isNotEmpty`，先渲染 `更多相关结果 (共 N 条)` 分区标题，再渲染 `StaggeredGrid.count`。
- 当 `topHitDetail == null`：
  - 不渲染 `SearchFeaturedHeroCard` 与 `更多相关结果` 分区标题；
  - `gridItems = items`（从索引 0 开始完整保留首条结果）；
  - 直接通过 `ColTypeResolver.buildFlowTiles` 按各条目自身 `col_type` 渲染原生布局，右侧 `SearchHotSidebar` 逻辑保持不变。

## 3. 文件拆分与行数约束

- `search_top_hit_hydrator.dart` 当前已有 474 行，接近 500 行硬红线；
- 将准入判断逻辑独立抽取至新建文件 `lib/presentation/pages/search/search_featured_hero_gate.dart`（控制在 ~120 行内），`search_top_hit_hydrator.dart` 仅新增轻量委托方法，确保所有修改和新增文件均远低于 500 行上限；
- 不修改 `AppSettings.isLikelyVideoOrAnimeRule` 与 `SearchTopHitHydrator.initialFromItem` 既有签名与语义，保证详情页聚合与现有测试零回归。
