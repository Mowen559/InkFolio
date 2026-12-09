import 'package:flutter/material.dart';
import '../../core/kernel/contribution_registry.dart';
import '../../core/toolkits/dsl_capability_install_helper.dart';
import '../dsl/dsl_editorial_theme_scope.dart';
import 'dsl_capability_providers_widgets.dart';

/// 内置可动态引用的能力装载与提供方管理组件 (`type: "CapabilityProviders"`)
class DslCapabilityProvidersPanel extends StatefulWidget {
  final Map<String, dynamic> props;
  final dynamic boundData;
  final String appId;
  final Future<void> Function(String providerId) onOpenProvider;
  final VoidCallback? onCapabilityMutated;

  const DslCapabilityProvidersPanel({
    super.key,
    required this.props,
    this.boundData,
    required this.appId,
    required this.onOpenProvider,
    this.onCapabilityMutated,
  });

  @override
  State<DslCapabilityProvidersPanel> createState() => _DslCapabilityProvidersPanelState();
}

class _DslCapabilityProvidersPanelState extends State<DslCapabilityProvidersPanel> {
  String _roleFilter = 'all';
  String? _busyKey;

  @override
  void initState() {
    super.initState();
    ContributionRegistry.instance.addListener(_onRegistryChanged);
  }

  @override
  void dispose() {
    ContributionRegistry.instance.removeListener(_onRegistryChanged);
    super.dispose();
  }

  void _onRegistryChanged() {
    if (mounted) setState(() {});
  }

  void _toast(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: isError ? Colors.red.shade700 : null),
    );
  }

  Future<void> _handleToggle(CapabilityProviderEntry entry, bool enabled) async {
    setState(() => _busyKey = entry.descriptor.uniqueKey);
    try {
      await DslCapabilityInstallHelper.toggleProvider(entry.descriptor.uniqueKey, enabled);
      widget.onCapabilityMutated?.call();
    } finally {
      if (mounted) setState(() => _busyKey = null);
    }
  }

  Future<void> _handleQuickInstall(CapabilityRequirement req) async {
    setState(() => _busyKey = 'install:${req.role}');
    try {
      final res = await DslCapabilityInstallHelper.tryInstallFromConfiguredRepo(req);
      if (res.ok) {
        _toast(res.message);
        widget.onCapabilityMutated?.call();
        return;
      }
      if (!mounted) return;
      final imported = await DslCapabilityInstallHelper.showQuickImportDialog(
        context,
        targetRequirement: req,
      );
      if (imported != null) {
        _toast(imported.message, isError: !imported.ok);
        if (imported.ok) widget.onCapabilityMutated?.call();
      }
    } catch (e) {
      _toast('安装失败: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busyKey = null);
    }
  }

  Future<void> _handleQuickImport() async {
    final res = await DslCapabilityInstallHelper.showQuickImportDialog(context);
    if (res != null) {
      _toast(res.message, isError: !res.ok);
      if (res.ok) widget.onCapabilityMutated?.call();
    }
  }

  Future<void> _handleRefresh() async {
    setState(() => _busyKey = 'refresh');
    try {
      await DslCapabilityInstallHelper.refreshContributions();
      widget.onCapabilityMutated?.call();
    } finally {
      if (mounted) setState(() => _busyKey = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reqs = DslCapabilityInstallHelper.parseRequirements(widget.props, widget.boundData);
    final showUnregistered = widget.props['showUnregistered'] != false;
    final allowToggle = widget.props['allowToggle'] != false;
    final allowQuickInstall = widget.props['allowQuickInstall'] != false;
    final snap = DslCapabilityInstallHelper.buildSnapshot(
      requirements: reqs,
      showUnregistered: showUnregistered,
    );

    final title = '${widget.props['title'] ?? '已装载能力提供方（Toolkit Providers）'}'.trim();
    final subtitle = '${widget.props['subtitle'] ?? ''}'.trim();
    final extraRoles = snap.extras.map((e) => e.descriptor.role).toSet().toList()..sort();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildTopHeader(theme, title, subtitle, snap, allowQuickInstall),
        if (snap.registered.isNotEmpty) ...[
          const SizedBox(height: 16),
          _buildSectionLabel(
            theme,
            '当前小程序注册能力（${snap.satisfiedCount}/${snap.registered.length} 已就绪）',
          ),
          const SizedBox(height: 8),
          DslGlassSurface(
            borderRadius: BorderRadius.circular(18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < snap.registered.length; i++) ...[
                  if (i > 0) Divider(height: 1, indent: 16, endIndent: 16, color: theme.dividerColor),
                  _buildRegisteredGroup(theme, snap.registered[i], allowToggle, allowQuickInstall),
                ],
              ],
            ),
          ),
        ],
        if (snap.extras.isNotEmpty || snap.registered.isEmpty) ...[
          const SizedBox(height: 18),
          _buildSectionLabel(
            theme,
            snap.registered.isEmpty
                ? '本机已装载能力提供方（${snap.extras.length}）'
                : '其他已装载能力提供方（${snap.extras.length}）',
          ),
          if (extraRoles.length > 1) ...[
            const SizedBox(height: 8),
            _buildRoleFilterBar(theme, extraRoles),
          ],
          const SizedBox(height: 8),
          _buildExtrasList(theme, snap.extras, allowToggle, allowQuickInstall),
        ],
      ],
    );
  }

  Widget _buildTopHeader(
    ThemeData theme,
    String title,
    String subtitle,
    CapabilitySnapshot snap,
    bool allowQuickInstall,
  ) {
    final summary = snap.registered.isNotEmpty
        ? '已就绪 ${snap.satisfiedCount}/${snap.registered.length} 项能力 · 本机共 ${snap.totalInstalled} 个提供方'
        : '本机共装载 ${snap.totalInstalled} 个能力提供方';
    return DslGlassSurface(
      borderRadius: BorderRadius.circular(18),
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                alignment: Alignment.center,
                child: Icon(Icons.extension_rounded, size: 20, color: theme.colorScheme.primary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: theme.colorScheme.onSurface)),
                    const SizedBox(height: 2),
                    Text(summary, style: TextStyle(fontSize: 12, color: theme.hintColor)),
                  ],
                ),
              ),
            ],
          ),
          if (subtitle.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(subtitle, style: TextStyle(fontSize: 12.5, color: theme.hintColor)),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (allowQuickInstall)
                CapabilityActionChip(
                  icon: Icons.download_for_offline_rounded,
                  label: '快速导入 / 安装',
                  primary: true,
                  onTap: _handleQuickImport,
                ),
              CapabilityActionChip(
                icon: Icons.storefront_rounded,
                label: '规则仓库',
                onTap: () => DslCapabilityInstallHelper.openMarket(context),
              ),
              CapabilityActionChip(
                icon: Icons.refresh_rounded,
                label: _busyKey == 'refresh' ? '同步中...' : '刷新同步',
                onTap: _busyKey == 'refresh' ? null : _handleRefresh,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSectionLabel(ThemeData theme, String text) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Text(
          text,
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: theme.hintColor),
        ),
      );

  Widget _buildRegisteredGroup(
    ThemeData theme,
    ResolvedCapabilityGroup group,
    bool allowToggle,
    bool allowQuickInstall,
  ) {
    final req = group.requirement;
    final satisfied = group.isSatisfied;
    final accent = satisfied ? const Color(0xFF10B981) : (req.required ? const Color(0xFFF59E0B) : theme.hintColor);
    final statusText = satisfied ? '已就绪 · ${group.providers.length} 个提供方' : (group.hasInstalled ? '已停用' : '未装载');

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(color: accent.withOpacity(0.14), shape: BoxShape.circle),
                alignment: Alignment.center,
                child: Icon(satisfied ? Icons.check_circle_rounded : Icons.layers_outlined, size: 16, color: accent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            req.title,
                            style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: theme.colorScheme.onSurface),
                          ),
                        ),
                        const SizedBox(width: 8),
                        CapabilityStatusBadge(text: statusText, color: accent),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      req.description.isNotEmpty ? '${req.role} · ${req.description}' : req.role,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                    ),
                  ],
                ),
              ),
              if (!group.hasInstalled && allowQuickInstall) ...[
                const SizedBox(width: 8),
                CapabilityActionChip(
                  icon: Icons.bolt_rounded,
                  label: _busyKey == 'install:${req.role}' ? '安装中...' : '快速安装',
                  primary: true,
                  onTap: _busyKey == 'install:${req.role}' ? null : () => _handleQuickInstall(req),
                ),
              ],
            ],
          ),
          if (group.providers.isNotEmpty) ...[
            const SizedBox(height: 10),
            for (final entry in group.providers)
              CapabilityProviderTile(
                entry: entry,
                allowToggle: allowToggle,
                compact: true,
                busy: _busyKey == entry.descriptor.uniqueKey,
                onOpen: () => widget.onOpenProvider(entry.descriptor.providerId),
                onToggle: (val) => _handleToggle(entry, val),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildRoleFilterBar(ThemeData theme, List<String> roles) {
    final chips = ['all', ...roles];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (var i = 0; i < chips.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            ChoiceChip(
              label: Text(chips[i] == 'all' ? '全部角色' : chips[i], style: const TextStyle(fontSize: 12)),
              selected: _roleFilter == chips[i],
              onSelected: (_) => setState(() => _roleFilter = chips[i]),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildExtrasList(
    ThemeData theme,
    List<CapabilityProviderEntry> extras,
    bool allowToggle,
    bool allowQuickInstall,
  ) {
    final visible = _roleFilter == 'all' ? extras : extras.where((e) => e.descriptor.role == _roleFilter).toList();
    if (visible.isEmpty) {
      return DslGlassSurface(
        borderRadius: BorderRadius.circular(18),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 26),
        child: Column(
          children: [
            Text('暂未装载其他能力提供方', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: theme.colorScheme.onSurface)),
            const SizedBox(height: 6),
            Text('可通过规则仓库、链接或本地文件快速安装扩展组件。', style: TextStyle(fontSize: 12, color: theme.hintColor)),
            if (allowQuickInstall) ...[
              const SizedBox(height: 12),
              CapabilityActionChip(icon: Icons.add_circle_outline_rounded, label: '快速安装组件', primary: true, onTap: _handleQuickImport),
            ],
          ],
        ),
      );
    }
    return DslGlassSurface(
      borderRadius: BorderRadius.circular(18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < visible.length; i++) ...[
            if (i > 0) Divider(height: 1, indent: 56, color: theme.dividerColor),
            CapabilityProviderTile(
              entry: visible[i],
              allowToggle: allowToggle,
              compact: false,
              busy: _busyKey == visible[i].descriptor.uniqueKey,
              onOpen: () => widget.onOpenProvider(visible[i].descriptor.providerId),
              onToggle: (val) => _handleToggle(visible[i], val),
            ),
          ],
        ],
      ),
    );
  }
}
