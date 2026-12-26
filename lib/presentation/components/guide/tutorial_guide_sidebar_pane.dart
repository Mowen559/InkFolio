import 'package:flutter/material.dart';
import '../../../core/auth/cloud_auth_service.dart';
import '../../../core/guide/feature_guide_anchor_registry.dart';
import '../../../core/guide/feature_guide_models.dart';
import '../../../core/market/tutorial_guide_service.dart';
import '../tv_focusable_card.dart';
import '../../pages/market/plaza_author_profile_sheet.dart';
import '../../pages/market/plaza_comment_tile.dart';
import '../../pages/sync/cloud_auth_subpage.dart';
import 'developer_manual_entry_card.dart';
import 'tutorial_share_dialog.dart';
import 'tutorial_video_preview_dialog.dart';

/// 侧边栏独立「教程引导」主面板：上半区为软件内交互式聚光灯引导，下半区为云端可控与社区分享的视频外链教程（支持 B 站等）
class TutorialGuideSidebarPane extends StatefulWidget {
  final VoidCallback? onCloseSidebar;
  final Future<bool> Function(Uri uri)? launcherOverride;
  final bool embedVideoWebview;

  const TutorialGuideSidebarPane({
    super.key,
    this.onCloseSidebar,
    this.launcherOverride,
    this.embedVideoWebview = true,
  });

  @override
  State<TutorialGuideSidebarPane> createState() => _TutorialGuideSidebarPaneState();
}

class _TutorialGuideSidebarPaneState extends State<TutorialGuideSidebarPane> {
  final _searchCtrl = TextEditingController();
  TutorialPolicy _policy = const TutorialPolicy();
  List<TutorialGuideItem> _items = const [];
  String _scope = 'all'; // all | official | community | mine
  String _category = 'all';
  bool _loading = true;
  String? _loadError;

  static const _categories = [
    ('all', '全部'),
    ('getting_started', '新手入门'),
    ('import', '导入配置'),
    ('player', '播放设置'),
    ('authoring', '规则开发'),
  ];

  static const _catLabels = {
    'getting_started': '新手入门',
    'import': '导入配置',
    'player': '播放设置',
    'authoring': '规则开发',
    'other': '其他技巧',
  };

  @override
  void initState() {
    super.initState();
    CloudAuthService.instance.addListener(_onAuthChanged);
    _load();
  }

  @override
  void dispose() {
    CloudAuthService.instance.removeListener(_onAuthChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onAuthChanged() {
    if (!mounted) return;
    setState(() {
      if (CloudAuthService.instance.isOfflineOnlyMode && _scope == 'mine') {
        _scope = 'all';
      }
    });
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final res = await TutorialGuideService.instance.fetchPublic(
        scope: _scope,
        category: _category,
        keyword: _searchCtrl.text.trim(),
      );
      if (!mounted) return;
      setState(() {
        _policy = res.policy;
        _items = res.records;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _loadError = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _startInAppGuide([GuideChapter? chapter]) {
    if (chapter != GuideChapter.sidebarGuide &&
        chapter != GuideChapter.mcpSetup) {
      widget.onCloseSidebar?.call();
    }
    FeatureGuideAnchorRegistry.instance.requestStartGuide(chapter: chapter);
  }

  Future<void> _openShareDialog() async {
    if (!CloudAuthService.instance.isLoggedIn) {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => const CloudAuthSubpage()));
      return;
    }
    if (!mounted) return;
    await TutorialShareDialog.show(context, onShared: _load);
  }

  Future<void> _toggleLike(TutorialGuideItem item) async {
    if (!CloudAuthService.instance.isLoggedIn) {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => const CloudAuthSubpage()));
      return;
    }
    try {
      final res = await TutorialGuideService.instance.toggleLike(item.id);
      if (!mounted) return;
      setState(() {
        _items = _items
            .map((e) => e.id == item.id ? e.copyWith(likedByMe: res.liked, likeCount: res.likeCount) : e)
            .toList();
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
        );
      }
    }
  }

  Future<void> _deleteItem(TutorialGuideItem item) async {
    try {
      await TutorialGuideService.instance.deleteMyTutorial(item.id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已删除教程')));
        _load();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final offlineOnly = CloudAuthService.instance.isOfflineOnlyMode;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 8),
          child: Row(
            children: [
              Icon(Icons.ondemand_video_outlined, size: 18, color: colors.primary),
              const SizedBox(width: 6),
              const Expanded(
                child: Text('教程引导', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
              ),
              if (!offlineOnly && _policy.allowUserShare && _policy.showVideoGuides)
                FilledButton.tonalIcon(
                  key: const ValueKey('tutorial_share_btn'),
                  onPressed: _openShareDialog,
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  ),
                  icon: const Icon(Icons.add_link_rounded, size: 15),
                  label: const Text('分享视频', style: TextStyle(fontSize: 11.5)),
                ),
              IconButton(
                icon: const Icon(Icons.refresh_rounded, size: 18),
                tooltip: '刷新教程',
                visualDensity: VisualDensity.compact,
                onPressed: _load,
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 16),
            children: [
              if (_policy.showBuiltinGuide) ...[
                _buildBuiltinSection(theme, colors),
                const SizedBox(height: 10),
                DeveloperManualEntryCard(onCloseSidebar: widget.onCloseSidebar),
                const SizedBox(height: 14),
              ],
              if (_policy.showVideoGuides) ...[
                _buildVideoHeader(theme, offlineOnly),
                const SizedBox(height: 8),
                if (_loading)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 28),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_loadError != null)
                  _buildNoticeBox(theme, '暂无法连接云端视频教程，软件内引导仍可离线正常使用')
                else if (_items.isEmpty)
                  _buildNoticeBox(theme, '暂无匹配的视频教程，欢迎分享优质 B 站教学视频')
                else
                  for (final item in _items) ...[
                    _buildVideoCard(theme, colors, item, offlineOnly),
                    const SizedBox(height: 8),
                  ],
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildBuiltinSection(ThemeData theme, ColorScheme colors) {
    return Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: colors.primaryContainer.withOpacity(0.28),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.primary.withOpacity(0.22)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome_outlined, size: 16, color: colors.primary),
              const SizedBox(width: 6),
              const Expanded(
                child: Text('软件内交互引导', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
              ),
              FilledButton(
                key: const ValueKey('tutorial_builtin_full_btn'),
                onPressed: () => _startInAppGuide(),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                ),
                child: const Text('全程漫游', style: TextStyle(fontSize: 11.5)),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '实时聚光灯定位页面控件，零门槛上手导入、浏览与侧边栏操作。',
            style: TextStyle(fontSize: 11.5, color: theme.hintColor),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final ch in GuideChapter.values)
                ActionChip(
                  key: ValueKey('tutorial_chapter_${ch.name}'),
                  avatar: Icon(ch.icon, size: 14, color: colors.primary),
                  label: Text(ch.title, style: const TextStyle(fontSize: 11.5)),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _startInAppGuide(ch),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildVideoHeader(ThemeData theme, bool offlineOnly) {
    final scopes = <(String, String)>[
      ('all', '全部视频'),
      ('official', '官方'),
      ('community', '社区分享'),
      if (!offlineOnly && CloudAuthService.instance.isLoggedIn) ('mine', '我的投稿'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('视频外链教学（支持 B 站等）', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final s in scopes)
              ChoiceChip(
                label: Text(s.$2, style: const TextStyle(fontSize: 11.5)),
                selected: _scope == s.$1,
                visualDensity: VisualDensity.compact,
                onSelected: (_) {
                  setState(() => _scope = s.$1);
                  _load();
                },
              ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _searchCtrl,
                decoration: InputDecoration(
                  hintText: '搜索视频教程或作者...',
                  prefixIcon: const Icon(Icons.search_rounded, size: 16),
                  border: const OutlineInputBorder(),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                  suffixIcon: _searchCtrl.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.close_rounded, size: 15),
                          onPressed: () {
                            _searchCtrl.clear();
                            _load();
                          },
                        )
                      : null,
                ),
                onSubmitted: (_) => _load(),
              ),
            ),
            const SizedBox(width: 8),
            DropdownButton<String>(
              value: _category,
              underline: const SizedBox.shrink(),
              items: [
                for (final c in _categories) DropdownMenuItem(value: c.$1, child: Text(c.$2, style: const TextStyle(fontSize: 12))),
              ],
              onChanged: (v) {
                if (v == null) return;
                setState(() => _category = v);
                _load();
              },
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildNoticeBox(ThemeData theme, String text) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.35),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(text, textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: theme.hintColor)),
    );
  }

  Widget _buildVideoCard(ThemeData theme, ColorScheme colors, TutorialGuideItem item, bool offlineOnly) {
    final isBili = item.platform == 'BILIBILI';
    final platColor = isBili ? Colors.pinkAccent : colors.primary;
    final canDelete = !offlineOnly && item.ownedByMe && !item.official;

    return TvFocusable(
      key: ValueKey('tutorial_video_${item.id}'),
      borderRadius: BorderRadius.circular(12),
      onTap: () => TutorialVideoPreviewDialog.show(
        context,
        item,
        launcherOverride: widget.launcherOverride,
        embedWebview: widget.embedVideoWebview,
      ),
      builder: (context, focused) => Container(
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          color: focused ? colors.primaryContainer.withOpacity(0.28) : colors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: focused ? colors.primary : colors.outlineVariant.withOpacity(0.5)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(color: platColor.withOpacity(0.14), borderRadius: BorderRadius.circular(5)),
                  child: Text(isBili ? 'B站' : item.platform, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: platColor)),
                ),
                if (item.official)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(color: colors.primary.withOpacity(0.14), borderRadius: BorderRadius.circular(5)),
                    child: Text('官方', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: colors.primary)),
                  ),
                if (item.pinned)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(color: Colors.amber.withOpacity(0.18), borderRadius: BorderRadius.circular(5)),
                    child: const Text('置顶', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Colors.orange)),
                  ),
                Text(_catLabels[item.category] ?? item.category, style: TextStyle(fontSize: 11, color: theme.hintColor)),
                if (item.durationText.isNotEmpty) Text(item.durationText, style: TextStyle(fontSize: 11, color: theme.hintColor)),
              ],
            ),
            const SizedBox(height: 6),
            Text(item.title, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
            if (item.summary.isNotEmpty) ...[
              const SizedBox(height: 3),
              Text(item.summary, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: theme.hintColor)),
            ],
            const SizedBox(height: 8),
            Row(
              children: [
                InkWell(
                  onTap: offlineOnly
                      ? null
                      : () => PlazaAuthorProfileSheet.show(
                            context,
                            userId: item.ownerUserId,
                            initialName: item.ownerUsername,
                            initialAvatar: item.ownerAvatar,
                            onChanged: _load,
                          ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      PlazaUserAvatar(avatarUrl: item.ownerAvatar, displayName: item.ownerUsername, radius: 10),
                      const SizedBox(width: 5),
                      Text(item.ownerUsername, style: TextStyle(fontSize: 11.5, color: theme.hintColor)),
                    ],
                  ),
                ),
                const Spacer(),
                if (!offlineOnly)
                  InkWell(
                    onTap: () => _toggleLike(item),
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                      child: Row(
                        children: [
                          Icon(
                            item.likedByMe ? Icons.thumb_up_rounded : Icons.thumb_up_outlined,
                            size: 14,
                            color: item.likedByMe ? colors.primary : theme.hintColor,
                          ),
                          const SizedBox(width: 4),
                          Text('${item.likeCount}', style: TextStyle(fontSize: 11.5, color: theme.hintColor)),
                        ],
                      ),
                    ),
                  ),
                if (canDelete)
                  IconButton(
                    icon: const Icon(Icons.delete_outline_rounded, size: 16),
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                    onPressed: () => _deleteItem(item),
                  ),
                const SizedBox(width: 4),
                Icon(Icons.play_circle_outline_rounded, size: 18, color: colors.primary),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
