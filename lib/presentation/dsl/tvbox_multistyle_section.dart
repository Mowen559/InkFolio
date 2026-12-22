import 'package:flutter/material.dart';
import '../../core/toolkits/tvbox_style_helper.dart';
import '../components/hiker_image.dart';
import '../components/tv_focusable_card.dart';
import '../theme/deep_ui_tokens.dart';

/// TVBox / 猫源多样式连续同构分段渲染组件（`rect` / `oval` / `list` / `full` / `text` 五态 + TV 焦点）。
class TvboxMultistyleSection extends StatelessWidget {
  final List<Map<String, dynamic>> items;
  final dynamic classStyle;
  final dynamic resultStyle;
  final dynamic siteStyle;
  final TvboxStylePref userPref;
  final void Function(Map<String, dynamic> item, int index) onItemTap;

  const TvboxMultistyleSection({
    super.key,
    required this.items,
    this.classStyle,
    this.resultStyle,
    this.siteStyle,
    this.userPref = const TvboxStylePref(),
    required this.onItemTap,
  });

  double _gap() => switch (userPref.density) {
        TvboxDensity.compact => 8.0,
        TvboxDensity.relaxed => 18.0,
        TvboxDensity.normal => 12.0,
      };

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final tokens = DeepUiTokens.of(context);
    final gap = _gap();
    final segments = TvboxStyleHelper.segmentItemsByStyle(
      items,
      (it, _) => TvboxStyleHelper.resolveTvboxStyle(
        userPref: userPref,
        vodStyle: it['style'],
        classStyle: classStyle,
        resultStyle: resultStyle,
        siteStyle: siteStyle,
      ),
    );

    var cursor = 0;
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var s = 0; s < segments.length; s++) ...[
              if (s > 0) SizedBox(height: gap + 4),
              Builder(builder: (_) {
                final seg = segments[s];
                final startIdx = cursor;
                cursor += seg.items.length;
                return switch (seg.type) {
                  TvboxStyleType.full => _buildFull(tokens, seg.items, startIdx, gap),
                  TvboxStyleType.list => _buildList(tokens, seg.items, startIdx, gap),
                  TvboxStyleType.text => _buildText(tokens, seg.items, startIdx, gap, w),
                  TvboxStyleType.oval => _buildOval(tokens, seg.items, startIdx, gap, w),
                  TvboxStyleType.rect => _buildRect(tokens, seg.items, startIdx, seg.ratio, gap, w),
                };
              }),
            ],
          ],
        );
      },
    );
  }

  Widget _buildFull(DeepUiTokens tokens, List<Map<String, dynamic>> list, int startIdx, double gap) {
    return Column(
      children: [
        for (var i = 0; i < list.length; i++) ...[
          if (i > 0) SizedBox(height: gap),
          TvFocusable(
            borderRadius: BorderRadius.circular(tokens.radiusLg),
            onTap: () => onItemTap(list[i], startIdx + i),
            child: AspectRatio(
              aspectRatio: 16 / 7,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(tokens.radiusLg),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    HikerImage(imageUrl: '${list[i]['cover'] ?? list[i]['vod_pic'] ?? ''}', fit: BoxFit.cover),
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: [Color(0xD9000000), Colors.transparent],
                        ),
                      ),
                    ),
                    Positioned(
                      left: 14,
                      right: 14,
                      bottom: 12,
                      child: Row(
                        children: [
                          if ('${list[i]['vodTag'] ?? list[i]['vod_tag'] ?? ''}' == 'folder')
                            const Padding(
                              padding: EdgeInsets.only(right: 6),
                              child: Icon(Icons.folder_rounded, size: 17, color: Colors.white),
                            ),
                          Expanded(
                            child: Text(
                              '${list[i]['title'] ?? list[i]['vod_name'] ?? '未命名'}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildList(DeepUiTokens tokens, List<Map<String, dynamic>> list, int startIdx, double gap) {
    return Column(
      children: [
        for (var i = 0; i < list.length; i++) ...[
          if (i > 0) SizedBox(height: gap * 0.7),
          Builder(builder: (_) {
            final it = list[i];
            final isFolder = '${it['vodTag'] ?? it['vod_tag'] ?? ''}' == 'folder';
            final title = '${it['title'] ?? it['vod_name'] ?? '未命名'}';
            final badge = '${it['badge'] ?? it['vod_remarks'] ?? ''}'.trim();
            final meta = [it['year'], it['area'], it['typeName']]
                .map((e) => '${e ?? ''}'.trim())
                .where((s) => s.isNotEmpty)
                .join(' · ');
            return TvFocusable(
              borderRadius: BorderRadius.circular(tokens.radiusMd),
              onTap: () => onItemTap(it, startIdx + i),
              child: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: tokens.surface,
                  borderRadius: BorderRadius.circular(tokens.radiusMd),
                  border: Border.all(color: tokens.borderSubtle, width: 0.7),
                ),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: SizedBox(
                        width: 96,
                        height: 58,
                        child: HikerImage(imageUrl: '${it['cover'] ?? it['vod_pic'] ?? ''}', fit: BoxFit.cover),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              if (isFolder)
                                Padding(
                                  padding: const EdgeInsets.only(right: 4),
                                  child: Icon(Icons.folder_rounded, size: 15, color: tokens.accent),
                                ),
                              Expanded(
                                child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: tokens.textPrimary)),
                              ),
                            ],
                          ),
                          if (userPref.showSubtitle && meta.isNotEmpty) ...[
                            const SizedBox(height: 3),
                            Text(meta, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: tokens.textMuted)),
                          ],
                        ],
                      ),
                    ),
                    if (userPref.showBadge && badge.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(color: tokens.surfaceSubtle, borderRadius: BorderRadius.circular(6)),
                        child: Text(badge, style: TextStyle(fontSize: 10.5, color: tokens.textSecondary)),
                      ),
                  ],
                ),
              ),
            );
          }),
        ],
      ],
    );
  }

  Widget _buildText(DeepUiTokens tokens, List<Map<String, dynamic>> list, int startIdx, double gap, double w) {
    final cols = w >= 720 ? 4 : 2;
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: list.length,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: cols, mainAxisSpacing: gap, crossAxisSpacing: gap, mainAxisExtent: 42),
      itemBuilder: (_, i) {
        final it = list[i];
        final isFolder = '${it['vodTag'] ?? it['vod_tag'] ?? ''}' == 'folder';
        return TvFocusable(
          borderRadius: BorderRadius.circular(tokens.radiusMd),
          onTap: () => onItemTap(it, startIdx + i),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(color: tokens.surface, borderRadius: BorderRadius.circular(tokens.radiusMd), border: Border.all(color: tokens.borderSubtle, width: 0.7)),
            child: Row(
              children: [
                if (isFolder) Padding(padding: const EdgeInsets.only(right: 6), child: Icon(Icons.folder_rounded, size: 15, color: tokens.accent)),
                Expanded(child: Text('${it['title'] ?? it['vod_name'] ?? '未命名'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: tokens.textPrimary))),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildOval(DeepUiTokens tokens, List<Map<String, dynamic>> list, int startIdx, double gap, double w) {
    final cols = w >= 720 ? 6 : 3;
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: list.length,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: cols, mainAxisSpacing: gap, crossAxisSpacing: gap, childAspectRatio: 0.8),
      itemBuilder: (_, i) {
        final it = list[i];
        final title = '${it['title'] ?? it['vod_name'] ?? '未命名'}';
        final cover = '${it['cover'] ?? it['vod_pic'] ?? ''}'.trim();
        return TvFocusable(
          borderRadius: BorderRadius.circular(tokens.radiusLg),
          onTap: () => onItemTap(it, startIdx + i),
          child: Column(
            children: [
              Expanded(
                child: AspectRatio(
                  aspectRatio: 1,
                  child: ClipOval(
                    child: cover.isNotEmpty
                        ? HikerImage(imageUrl: cover, fit: BoxFit.cover)
                        : Container(
                            color: tokens.accentSoft,
                            alignment: Alignment.center,
                            child: Text(title.characters.first.toUpperCase(), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: tokens.accent)),
                          ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: tokens.textPrimary)),
            ],
          ),
        );
      },
    );
  }

  Widget _buildRect(DeepUiTokens tokens, List<Map<String, dynamic>> list, int startIdx, double ratio, double gap, double w) {
    final isWide = ratio >= 1.2;
    final cols = isWide ? (w >= 720 ? 4 : 2) : (userPref.density == TvboxDensity.compact ? (w >= 720 ? 6 : 3) : (w >= 720 ? 5 : 3));
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: list.length,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: cols, mainAxisSpacing: gap, crossAxisSpacing: gap, childAspectRatio: ratio * (userPref.showSubtitle ? 0.78 : 0.84)),
      itemBuilder: (_, i) {
        final it = list[i];
        final isFolder = '${it['vodTag'] ?? it['vod_tag'] ?? ''}' == 'folder';
        final title = '${it['title'] ?? it['vod_name'] ?? '未命名'}';
        final badge = '${it['badge'] ?? it['vod_remarks'] ?? ''}'.trim();
        return TvFocusable(
          borderRadius: BorderRadius.circular(tokens.radiusCard),
          onTap: () => onItemTap(it, startIdx + i),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(tokens.radiusCard),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      HikerImage(imageUrl: '${it['cover'] ?? it['vod_pic'] ?? ''}', fit: BoxFit.cover),
                      if (isFolder)
                        Positioned(top: 6, left: 6, child: Container(padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2), decoration: BoxDecoration(color: Colors.black.withOpacity(0.6), borderRadius: BorderRadius.circular(5)), child: const Icon(Icons.folder_rounded, size: 12, color: Colors.white))),
                      if (userPref.showBadge && badge.isNotEmpty)
                        Positioned(right: 6, bottom: 6, child: Container(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2), decoration: BoxDecoration(color: Colors.black.withOpacity(0.58), borderRadius: BorderRadius.circular(5)), child: Text(badge, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 10)))),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 5),
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: tokens.textPrimary)),
            ],
          ),
        );
      },
    );
  }
}
