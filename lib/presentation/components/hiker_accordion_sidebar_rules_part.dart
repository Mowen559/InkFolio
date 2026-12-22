part of 'hiker_accordion_sidebar.dart';

extension _HikerSidebarRuleNavigation on _HikerAccordionSidebarState {
  bool _isPrimaryRule(HikerRule r) {
    if (r.type == 'rule_interface' || r.type == 'sub_rule') return false;
    if (r.findRule == null &&
        r.sourceJson != null &&
        r.sourceJson!.contains('"type":"rule_interface"')) {
      return false;
    }
    if (CapabilityBaseRegistry.instance.isHiddenCapabilityRule(r)) return false;
    return true;
  }

  String _resolveGroupName(HikerRule rule) {
    final raw = (rule.group ?? '').trim();
    return (raw.isEmpty || raw == '默认' || raw == '未分类') ? '未分组' : raw;
  }

  String _resolveCategoryTag(HikerRule rule) {
    final grp = (rule.group ?? '').trim();
    if (grp.isNotEmpty && grp != '默认' && grp != '未分类') {
      if (grp == '影视' || grp == '视频') return '影视';
      if (grp == '音乐') return '音乐';
      if (grp == '小说' || grp == '阅读') return '小说';
      if (grp == '漫画' || grp == '动漫') return '漫画';
      if (grp == '听书' || grp == '音频') return '听书';
      if (grp == '模板') return '模板';
      if (grp == '工具') return '工具';
      return grp;
    }
    final title = rule.title.toLowerCase();
    final type = (rule.type ?? '').toLowerCase();
    if (type.contains('video') ||
        title.contains('影') ||
        title.contains('视') ||
        title.contains('看') ||
        title.contains('剧')) return '影视';
    if (type.contains('music') ||
        title.contains('音乐') ||
        title.contains('歌曲') ||
        title.contains('歌词') ||
        title.contains('fm') ||
        title.contains('酷狗') ||
        title.contains('网易云') ||
        title.contains('酷我') ||
        title.contains('咪咕') ||
        title.contains('qq音乐')) return '音乐';
    if (type.contains('novel') ||
        type.contains('book') ||
        title.contains('小说') ||
        title.contains('读') ||
        title.contains('书')) return '小说';
    if (type.contains('comic') ||
        type.contains('manga') ||
        title.contains('漫')) {
      return '漫画';
    }
    if (type.contains('audio') ||
        title.contains('音') ||
        title.contains('听书') ||
        title.contains('电台')) return '听书';
    if (type.contains('template') ||
        title.contains('模板') ||
        title.contains('template') ||
        title.contains('接口')) return '模板';
    if (type.contains('tool') ||
        title.contains('工具') ||
        title.contains('盒') ||
        title.contains('仓库') ||
        title.contains('盘')) return '工具';
    return '未分组';
  }

  List<SidebarGroupOption> _buildGroupOptions(List<HikerRule> primaryRules) {
    final counts = <String, int>{};
    for (final r in primaryRules) {
      final tag = _resolveCategoryTag(r);
      counts[tag] = (counts[tag] ?? 0) + 1;
    }
    final items = <SidebarGroupOption>[
      (id: '全部', label: '全部', count: primaryRules.length)
    ];
    for (final std in _HikerAccordionSidebarState._stdCategories) {
      if ((counts[std] ?? 0) > 0) {
        items.add((id: std, label: std, count: counts[std]!));
      }
    }
    final extras = counts.keys
        .where((k) =>
            !_HikerAccordionSidebarState._stdCategories.contains(k) &&
            k != '未分组' &&
            (counts[k] ?? 0) > 0)
        .toList()
      ..sort();
    for (final ext in extras) {
      items.add((id: ext, label: ext, count: counts[ext]!));
    }
    if ((counts['未分组'] ?? 0) > 0) {
      items.add((id: '未分组', label: '未分组', count: counts['未分组']!));
    }
    return items;
  }

  List<HikerRule> _computeVisibleRules(List<HikerRule> primaryRules) {
    final query = _searchQuery.trim().toLowerCase();
    final filtered = primaryRules.where((r) {
      if (_selectedGroup != '全部' && _resolveCategoryTag(r) != _selectedGroup) {
        return false;
      }
      if (query.isEmpty) return true;
      return r.title.toLowerCase().contains(query) ||
          r.author.toLowerCase().contains(query) ||
          (r.group ?? '').toLowerCase().contains(query);
    }).toList();

    final rawGrouped = <String, List<HikerRule>>{};
    for (final r in filtered) {
      rawGrouped.putIfAbsent(_resolveGroupName(r), () => []).add(r);
    }
    final grouped = <String, List<HikerRule>>{};
    for (final std in _HikerAccordionSidebarState._stdCategories) {
      if (rawGrouped.containsKey(std)) grouped[std] = rawGrouped.remove(std)!;
    }
    final rest = rawGrouped.keys.where((k) => k != '未分组').toList()..sort();
    for (final k in rest) {
      grouped[k] = rawGrouped.remove(k)!;
    }
    if (rawGrouped.containsKey('未分组')) {
      grouped['未分组'] = rawGrouped.remove('未分组')!;
    }
    return grouped.values.expand((e) => e).toList();
  }

  List<({SidebarNavSection id, String label, IconData icon, String? badge})>
      _buildNavEntries(
    int totalApps, {
    required int capabilityCount,
    required bool offlineOnly,
  }) {
    return [
      (
        id: SidebarNavSection.history,
        label: '最近浏览',
        icon: Icons.history_rounded,
        badge: null
      ),
      (
        id: SidebarNavSection.apps,
        label: '我的程序',
        icon: Icons.apps_rounded,
        badge: '$totalApps'
      ),
      (
        id: SidebarNavSection.sources,
        label: '源管理',
        icon: Icons.dns_outlined,
        badge: null
      ),
      (
        id: SidebarNavSection.downloads,
        label: '离线缓存',
        icon: Icons.download_for_offline_outlined,
        badge: null
      ),
      (
        id: SidebarNavSection.repo,
        label: '规则仓库',
        icon: Icons.cloud_download_outlined,
        badge: null
      ),
      (
        id: SidebarNavSection.capabilities,
        label: '能力底座',
        icon: Icons.extension_outlined,
        badge: capabilityCount > 0 ? '$capabilityCount' : null,
      ),
      (
        id: SidebarNavSection.share,
        label: '规则分享',
        icon: Icons.share_outlined,
        badge: null
      ),
      if (!offlineOnly)
        (
          id: SidebarNavSection.invite,
          label: '我的邀请',
          icon: Icons.confirmation_number_outlined,
          badge: null
        ),
      (
        id: SidebarNavSection.more,
        label: '工具管理',
        icon: Icons.handyman_outlined,
        badge: null
      ),
      (
        id: SidebarNavSection.guide,
        label: '教程引导',
        icon: Icons.ondemand_video_outlined,
        badge: null
      ),
      (
        id: SidebarNavSection.feedback,
        label: '问题反馈',
        icon: Icons.feedback_outlined,
        badge: null
      ),
      (
        id: SidebarNavSection.sponsor,
        label: '赞赏作者',
        icon: Icons.volunteer_activism_outlined,
        badge: null
      ),
      if (widget.onOpenSettings != null)
        (
          id: SidebarNavSection.settings,
          label: '系统设置',
          icon: Icons.settings_outlined,
          badge: null
        ),
    ];
  }
}
