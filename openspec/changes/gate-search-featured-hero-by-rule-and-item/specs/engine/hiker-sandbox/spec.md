# Hiker Sandbox Capability

## ADDED Requirements

### Requirement: Opt-In Featured Hero Card and Episode Hydration Gate in Search Results
The search presentation layer MUST promote the top search result to `SearchFeaturedHeroCard` and run async episode hydration only when both the rule and the top `RuleItem` satisfy opt-in media card eligibility, rendering all other search results natively via `ColTypeResolver.buildFlowTiles` from index `0`.

#### Scenario: Danmaku Box or Non-Cinema Rule Search Renders Natively Without Cinema Hero Card
- **WHEN** `SearchPage` displays search results from a danmaku/box applet (e.g., `dm盒子`), tool, netdisk, multi-source aggregator (`type == 'all'`), reading/comic/audio/music/live rule, or an item with a non-poster `col_type` (`text_*`, `icon_2..5`, `avatar`, `input`, `rich_text`, `long_text`, `flex_button`, `scroll_button`, `x5_webview_single`), missing poster cover, or UI prompt/command title
- **THEN** `SearchTopHitHydrator.tryBuildFeaturedDetail` returns `null` and `SearchTopHitHydrator.isEligibleForEpisodeHydration` returns `false`
- **AND** `SearchResultsBody` renders all returned items starting from index `0` via `ColTypeResolver.buildFlowTiles` without rendering `SearchFeaturedHeroCard` or the `"更多相关结果"` section header.

#### Scenario: Genuine Cinema Rule Search Result Retains Featured Hero and Hydration
- **WHEN** `SearchPage` displays search results from a cinema/video rule whose top result is a poster media card (`movie_*`, `pic_*`, or `card_pic_*`) with a valid cover image and actionable detail URL (or a structured media `DeepApp`)
- **THEN** `SearchTopHitHydrator.tryBuildFeaturedDetail` returns a non-null `SearchTopHitDetail` and triggers async episode hydration when applicable
- **AND** `SearchResultsBody` renders `SearchFeaturedHeroCard` for the top hit and renders remaining items under `"更多相关结果"`.
