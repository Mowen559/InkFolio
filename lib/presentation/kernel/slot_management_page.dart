import 'package:flutter/material.dart';
import '../../core/kernel/contribution_models.dart';
import '../../core/kernel/contribution_registry.dart';
import '../../core/kernel/custom_slot_models.dart';
import '../../core/kernel/slot_mount_models.dart';
import 'custom_slot_dialogs.dart';
import 'kernel_slot_bar.dart';
import 'slot_management_domains.dart';

/// 独立「插槽管理」页面：按 主页 / 侧边栏 / 视频播放器 / 音频播放器 分域统一治理双轨插槽
class SlotManagementPage extends StatefulWidget {
  final SlotManageDomain initialDomain;

  const SlotManagementPage({
    super.key,
    this.initialDomain = SlotManageDomain.home,
  });

  static Future<void> open(
    BuildContext context, {
    SlotManageDomain initialDomain = SlotManageDomain.home,
  }) =>
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => SlotManagementPage(initialDomain: initialDomain),
        ),
      );

  @override
  State<SlotManagementPage> createState() => _SlotManagementPageState();
}

class _SlotManagementPageState extends State<SlotManagementPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: SlotManageDomain.values.length,
      vsync: this,
      initialIndex: widget.initialDomain.index,
    );
    UserCustomSlotStore.instance.ensureLoaded();
    UserSlotMountStore.instance.ensureLoaded();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  SlotManageDomain get _currentDomain =>
      SlotManageDomain.values[_tabController.index];

  bool _isExclusiveSlot(String slotId) =>
      slotId == 'home.surface' || slotId == 'player.background';

  String? _activeKeyFor(String slotId) {
    final ext = ContributionRegistry.instance.extensions;
    if (slotId == 'home.surface') return ext.activeHomeSurfaceKey;
    if (slotId == 'player.background') return ext.activeAudioBackgroundKey;
    return null;
  }

  Future<void> _setActiveKeyFor(String slotId, String? uniqueKey) {
    if (slotId == 'home.surface') {
      return UserSlotMountStore.instance.setActiveHomeSurface(uniqueKey);
    }
    return UserSlotMountStore.instance.setActiveAudioBackground(uniqueKey);
  }

  String? _presetMediaTypeFor(SlotManageDomain domain) => switch (domain) {
        SlotManageDomain.videoPlayer => 'video',
        SlotManageDomain.audioPlayer => 'audio',
        _ => null,
      };

  @override
  Widget build(BuildContext context) {
    final listenable = Listenable.merge([
      UserCustomSlotStore.instance,
      UserSlotMountStore.instance,
      ContributionRegistry.instance,
    ]);
    return Scaffold(
      appBar: AppBar(
        title: const Text('插槽管理'),
        actions: [
          TextButton.icon(
            key: const ValueKey('slot_page_mount_rule_btn'),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('挂载规则'),
            onPressed: () => showMountRuleToSlotDialog(
              context,
              domain: _currentDomain,
              presetMediaType: _presetMediaTypeFor(_currentDomain),
            ),
          ),
          IconButton(
            key: const ValueKey('slot_page_create_custom_btn'),
            icon: const Icon(Icons.dashboard_customize_outlined),
            tooltip: '新建自定义插槽',
            onPressed: () => showCustomSlotEditDialog(
              context,
              initialDomain: _currentDomain,
            ),
          ),
          IconButton(
            key: const ValueKey('slot_page_import_bundle_btn'),
            icon: const Icon(Icons.folder_zip_outlined),
            tooltip: '导入编译前端包 (.zip)',
            onPressed: () => importWebBundleWithFeedback(context),
          ),
          const SizedBox(width: 4),
        ],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: [
            for (final domain in SlotManageDomain.values)
              Tab(
                icon: Icon(domain.icon, size: 18),
                text: domain.label,
              ),
          ],
        ),
      ),
      body: AnimatedBuilder(
        animation: listenable,
        builder: (context, _) {
          final ext = ContributionRegistry.instance.extensions;
          final allSlots = ext.allRegisteredSlots;
          final rawOrder = ext.exportAssembly()['slotOrder'];
          final orderMap = rawOrder is Map
              ? rawOrder.map((k, v) => MapEntry('$k', int.tryParse('$v') ?? 100))
              : const <String, int>{};

          return TabBarView(
            controller: _tabController,
            children: [
              for (final domain in SlotManageDomain.values)
                _buildDomainPane(context, domain, allSlots, orderMap),
            ],
          );
        },
      ),
    );
  }

  Widget _buildDomainPane(
    BuildContext context,
    SlotManageDomain domain,
    List<ContributedSlotDescriptor> allSlots,
    Map<String, int> orderMap,
  ) {
    final customSlots = UserCustomSlotStore.instance.slotsForDomain(domain.name);
    final defs = <SlotDefinitionMeta>[
      ...kSlotDomainDefinitions[domain]!,
      for (final cs in customSlots)
        SlotDefinitionMeta(
          id: cs.id,
          label: '${cs.label}（自定义）',
          description: cs.description.isNotEmpty
              ? cs.description
              : '允许载体：${cs.allowedCarriers.map((c) => c.label).join(' / ')}',
        ),
    ];
    final ext = ContributionRegistry.instance.extensions;
    var totalCount = 0;
    var enabledCount = 0;
    final groups = <({SlotDefinitionMeta meta, List<ContributedSlotDescriptor> items})>[];
    for (final def in defs) {
      final items = filterDomainSlotEntries(allSlots, def, orderMap: orderMap);
      totalCount += items.length;
      if (_isExclusiveSlot(def.id)) {
        final activeKey = _activeKeyFor(def.id);
        enabledCount += (activeKey != null && items.any((s) => s.uniqueKey == activeKey)) ? 1 : 0;
      } else {
        enabledCount += items.where((s) => ext.isSlotEnabled(s.uniqueKey)).length;
      }
      groups.add((meta: def, items: items));
    }

    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: cs.surfaceContainerLow,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: cs.outlineVariant.withOpacity(0.4)),
          ),
          child: Row(
            children: [
              Icon(domain.icon, size: 18, color: cs.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${domain.label}插槽：共 $totalCount 项挂载，已启用 $enabledCount 项',
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
              Text('${defs.length} 个插槽位', style: TextStyle(fontSize: 12, color: theme.hintColor)),
            ],
          ),
        ),
        const SizedBox(height: 14),
        for (final grp in groups) ...[
          _buildSlotSection(context, domain, grp.meta, grp.items),
          const SizedBox(height: 14),
        ],
      ],
    );
  }

  Widget _buildSlotSection(
    BuildContext context,
    SlotManageDomain domain,
    SlotDefinitionMeta meta,
    List<ContributedSlotDescriptor> items,
  ) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final ext = ContributionRegistry.instance.extensions;
    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.outlineVariant.withOpacity(0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${meta.label}  ·  ${meta.id}',
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 2),
                      Text(meta.description, style: TextStyle(fontSize: 12, color: theme.hintColor)),
                    ],
                  ),
                ),
                if (meta.id.startsWith('custom.')) ...[
                  Builder(builder: (_) {
                    final def = UserCustomSlotStore.instance.findById(meta.id);
                    if (def == null) return const SizedBox.shrink();
                    return Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.edit_outlined, size: 17),
                          tooltip: '编辑自定义插槽',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => showCustomSlotEditDialog(
                            context,
                            initialDomain: domain,
                            existing: def,
                          ),
                        ),
                        IconButton(
                          icon: Icon(
                            def.enabled ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                            size: 17,
                          ),
                          tooltip: def.enabled ? '停用自定义插槽' : '启用自定义插槽',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => UserCustomSlotStore.instance.setEnabled(def.id, !def.enabled),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_forever_outlined, size: 17),
                          tooltip: '删除自定义插槽',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => UserCustomSlotStore.instance.removeCustomSlot(def.id),
                        ),
                      ],
                    );
                  }),
                ],
                if (_isExclusiveSlot(meta.id) && _activeKeyFor(meta.id) != null)
                  TextButton(
                    onPressed: () => _setActiveKeyFor(meta.id, null),
                    child: const Text('恢复默认'),
                  ),
                TextButton.icon(
                  icon: const Icon(Icons.add_rounded, size: 16),
                  label: const Text('挂载'),
                  onPressed: () => showMountRuleToSlotDialog(
                    context,
                    domain: domain,
                    presetSlotId: meta.id,
                    presetMediaType: _presetMediaTypeFor(domain),
                    lockSlot: true,
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
              child: Text(
                '暂无挂载项',
                style: TextStyle(fontSize: 12.5, color: theme.hintColor),
              ),
            )
          else
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) const Divider(height: 1, indent: 14, endIndent: 14),
              _buildSlotItemRow(
                context,
                meta.id,
                items,
                i,
                _isExclusiveSlot(meta.id)
                    ? _activeKeyFor(meta.id) == items[i].uniqueKey
                    : ext.isSlotEnabled(items[i].uniqueKey),
              ),
            ],
        ],
      ),
    );
  }

  Widget _buildSlotItemRow(
    BuildContext context,
    String slotName,
    List<ContributedSlotDescriptor> items,
    int index,
    bool enabled,
  ) {
    final desc = items[index];
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final carrier = SlotCarrier.fromKey(desc.carrier);
    final canRemove = desc.source != 'author';
    final isExclusive = _isExclusiveSlot(slotName);
    final activeBadgeText = slotName == 'home.surface' ? '当前主页' : '当前背景';
    final showPresentationBadge = slotName == 'player.sidePanel' ||
        slotName.startsWith('player.bottomBar.');
    final rawLabel = desc.label.isNotEmpty ? desc.label : desc.providerId;
    final hasTemplateLabel = rawLabel.contains(r'${');
    final displayTitle = hasTemplateLabel ? '动态标题项' : rawLabel;
    final sourceLabel = switch (desc.source) {
      'user' => '用户挂载',
      'bundle' => '前端包',
      _ => '规则声明',
    };

    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      onTap: isExclusive
          ? () => _setActiveKeyFor(slotName, enabled ? null : desc.uniqueKey)
          : null,
      leading: CircleAvatar(
        radius: 17,
        backgroundColor: enabled ? cs.primaryContainer : cs.surfaceContainerHighest,
        child: Icon(
          KernelSlotBar.resolveSlotIcon(desc.icon),
          size: 17,
          color: enabled ? cs.onPrimaryContainer : theme.hintColor,
        ),
      ),
      title: Wrap(
        spacing: 6,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            displayTitle,
            style: TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: 13.5,
              color: enabled ? null : theme.hintColor,
            ),
          ),
          if (isExclusive && enabled) _buildMiniTag(activeBadgeText, cs.primaryContainer),
          _buildMiniTag(sourceLabel, canRemove ? cs.secondaryContainer : cs.surfaceContainerHighest),
          _buildMiniTag(carrier.label, cs.surfaceContainerHighest),
          if (showPresentationBadge)
            _buildMiniTag(SlotPresentation.fromKey(desc.presentation).label, cs.tertiaryContainer),
        ],
      ),
      subtitle: Text(
        [
          '来源：${desc.providerId}',
          if (hasTemplateLabel) '模板：$rawLabel',
          if (desc.when != null && desc.when!.trim().isNotEmpty) '条件：${desc.when}',
        ].join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 11.5, color: theme.hintColor),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!isExclusive && items.length > 1) ...[
            IconButton(
              icon: const Icon(Icons.arrow_upward_rounded, size: 16),
              tooltip: '上移',
              visualDensity: VisualDensity.compact,
              onPressed: index == 0
                  ? null
                  : () => UserSlotMountStore.instance.moveSlotItem(slotName, items, index, index - 1),
            ),
            IconButton(
              icon: const Icon(Icons.arrow_downward_rounded, size: 16),
              tooltip: '下移',
              visualDensity: VisualDensity.compact,
              onPressed: index == items.length - 1
                  ? null
                  : () => UserSlotMountStore.instance.moveSlotItem(slotName, items, index, index + 1),
            ),
          ],
          if (isExclusive)
            Radio<String>(
              value: desc.uniqueKey,
              groupValue: _activeKeyFor(slotName),
              toggleable: true,
              onChanged: (val) => _setActiveKeyFor(slotName, val),
            )
          else
            Switch.adaptive(
              value: enabled,
              onChanged: (val) => UserSlotMountStore.instance.setSlotEnabled(desc.uniqueKey, val),
            ),
          if (canRemove)
            IconButton(
              icon: const Icon(Icons.delete_outline_rounded, size: 18),
              tooltip: '移除挂载',
              visualDensity: VisualDensity.compact,
              onPressed: () => UserSlotMountStore.instance.removeMount(desc.uniqueKey),
            ),
        ],
      ),
    );
  }

  Widget _buildMiniTag(String text, Color bg) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
        child: Text(text, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w500)),
      );
}
