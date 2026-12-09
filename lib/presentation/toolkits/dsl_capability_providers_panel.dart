import 'package:flutter/material.dart';
import '../../core/kernel/contribution_registry.dart';
import '../../core/toolkits/dsl_app_capability_binding_store.dart';
import '../../core/toolkits/dsl_capability_install_helper.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../dsl/dsl_editorial_theme_scope.dart';
import 'dsl_capability_providers_widgets.dart';

/// 内置按小程序隔离的双分区能力组件 (`type: "CapabilityProviders"`)
class DslCapabilityProvidersPanel extends StatefulWidget {
  final DeepAppPackage? hostPkg;
  final Map<String, dynamic> props;
  final dynamic boundData;
  final String appId;
  final Future<void> Function(String providerId) onOpenProvider;
  final VoidCallback? onCapabilityMutated;
  final VoidCallback? onBackToSettings;

  const DslCapabilityProvidersPanel({
    super.key,
    this.hostPkg,
    required this.props,
    this.boundData,
    required this.appId,
    required this.onOpenProvider,
    this.onCapabilityMutated,
    this.onBackToSettings,
  });

  @override
  State<DslCapabilityProvidersPanel> createState() => _DslCapabilityProvidersPanelState();
}

class _DslCapabilityProvidersPanelState extends State<DslCapabilityProvidersPanel> {
  String? _busyKey;
  bool _showOtherPlugins = false;

  @override
  void initState() {
    super.initState();
    ContributionRegistry.instance.addListener(_onRegistryChanged);
    DslAppCapabilityBindingStore.ensureLoaded(widget.appId).then((_) {
      if (mounted) setState(() {});
    });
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

  Future<void> _toggleExport(ExportedCapabilityItem item, bool enabled) async {
    setState(() => _busyKey = item.uniqueKey);
    try {
      await DslCapabilityInstallHelper.toggleExportProvider(item.uniqueKey, enabled);
      widget.onCapabilityMutated?.call();
    } finally {
      if (mounted) setState(() => _busyKey = null);
    }
  }

  Future<void> _toggleDependency(DependencyPluginItem plugin, bool enabled) async {
    setState(() => _busyKey = plugin.resolvedAppId);
    try {
      await DslCapabilityInstallHelper.toggleDependencyForHost(widget.appId, plugin.resolvedAppId, enabled);
      widget.onCapabilityMutated?.call();
    } finally {
      if (mounted) setState(() => _busyKey = null);
    }
  }

  Future<void> _installPlugin(DependencyPluginItem plugin) async {
    final key = plugin.resolvedAppId.isNotEmpty ? plugin.resolvedAppId : plugin.requirement.role;
    setState(() => _busyKey = 'install:$key');
    try {
      final res = await DslCapabilityInstallHelper.installDependencyInPlace(
        plugin.requirement,
        hostAppId: widget.appId,
      );
      if (res.ok) {
        _toast(res.message);
        widget.onCapabilityMutated?.call();
        return;
      }
      if (!mounted) return;
      final imported = await DslCapabilityInstallHelper.showQuickImportDialog(
        context,
        targetRequirement: plugin.requirement,
        hostAppId: widget.appId,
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
    final res = await DslCapabilityInstallHelper.showQuickImportDialog(context, hostAppId: widget.appId);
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
    final allowToggle = widget.props['allowToggle'] != false;
    final allowQuickInstall = widget.props['allowQuickInstall'] != false;
    final snap = DslCapabilityInstallHelper.buildSnapshot(
      hostPkg: widget.hostPkg,
      hostAppId: widget.appId,
      requirements: reqs,
      showOtherPlugins: _showOtherPlugins || widget.props['showOtherPlugins'] == true,
    );

    final appName = widget.hostPkg?.name ?? widget.appId;
    final title = '${widget.props['title'] ?? '$appName · 能力组件与插件'}'.trim();
    final subtitle = '${widget.props['subtitle'] ?? ''}'.trim();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildHeader(theme, title, subtitle, snap, allowQuickInstall),
        const SizedBox(height: 16),
        _sectionLabel(theme, '一、当前小程序对外提供的能力（${snap.exports.length}）'),
        const SizedBox(height: 8),
        _buildExportsSection(theme, snap.exports, allowToggle),
        const SizedBox(height: 18),
        _sectionLabel(
          theme,
          snap.dependencies.isNotEmpty
              ? '二、需要外部插件完善的功能（${snap.readyDependencyCount}/${snap.dependencies.length} 已就绪）'
              : '二、已安装的扩展 DSL 插件（${snap.otherPlugins.length}）',
        ),
        const SizedBox(height: 8),
        _buildPluginsSection(
          theme,
          snap.dependencies.isNotEmpty ? snap.dependencies : snap.otherPlugins,
          allowToggle,
          allowQuickInstall,
        ),
        if (snap.dependencies.isNotEmpty) ...[
          const SizedBox(height: 14),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => _showOtherPlugins = !_showOtherPlugins),
              icon: Icon(_showOtherPlugins ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 18),
              label: Text(_showOtherPlugins ? '收起本机其他已安装插件' : '查看本机其他已安装插件'),
            ),
          ),
          if (_showOtherPlugins && snap.otherPlugins.isNotEmpty)
            _buildPluginsSection(theme, snap.otherPlugins, allowToggle, allowQuickInstall),
        ],
      ],
    );
  }

  Widget _buildHeader(
    ThemeData theme,
    String title,
    String subtitle,
    CapabilitySnapshot snap,
    bool allowQuickInstall,
  ) {
    final summary = snap.dependencies.isNotEmpty
        ? '对外导出 ${snap.exports.length} 项 · 依赖插件已就绪 ${snap.readyDependencyCount}/${snap.dependencies.length}'
        : '对外导出 ${snap.exports.length} 项能力';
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
            const SizedBox(height: 8),
            Text(subtitle, style: TextStyle(fontSize: 12.5, color: theme.hintColor)),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (widget.onBackToSettings != null)
                CapabilityActionChip(
                  icon: Icons.arrow_back_rounded,
                  label: '返回设置',
                  onTap: widget.onBackToSettings,
                ),
              if (allowQuickInstall)
                CapabilityActionChip(
                  icon: Icons.download_for_offline_rounded,
                  label: '导入外部组件',
                  primary: true,
                  onTap: _handleQuickImport,
                ),
              CapabilityActionChip(
                icon: Icons.refresh_rounded,
                label: _busyKey == 'refresh' ? '同步中...' : '刷新状态',
                onTap: _busyKey == 'refresh' ? null : _handleRefresh,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _sectionLabel(ThemeData theme, String text) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Text(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: theme.hintColor)),
      );

  Widget _buildExportsSection(ThemeData theme, List<ExportedCapabilityItem> items, bool allowToggle) {
    if (items.isEmpty) {
      return DslGlassSurface(
        borderRadius: BorderRadius.circular(18),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
        child: Text('当前小程序未向外声明公开能力（仅消费外部依赖插件）', style: TextStyle(fontSize: 12.5, color: theme.hintColor)),
      );
    }
    return DslGlassSurface(
      borderRadius: BorderRadius.circular(18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) Divider(height: 1, indent: 56, color: theme.dividerColor),
            CapabilityExportTile(
              item: items[i],
              allowToggle: allowToggle,
              busy: _busyKey == items[i].uniqueKey,
              onToggle: (v) => _toggleExport(items[i], v),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPluginsSection(
    ThemeData theme,
    List<DependencyPluginItem> plugins,
    bool allowToggle,
    bool allowQuickInstall,
  ) {
    if (plugins.isEmpty) {
      return DslGlassSurface(
        borderRadius: BorderRadius.circular(18),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        child: Text('暂未装载扩展插件，可通过上方「导入外部组件」接入', style: TextStyle(fontSize: 12.5, color: theme.hintColor)),
      );
    }
    return DslGlassSurface(
      borderRadius: BorderRadius.circular(18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < plugins.length; i++) ...[
            if (i > 0) Divider(height: 1, indent: 60, color: theme.dividerColor),
            CapabilityPluginCard(
              plugin: plugins[i],
              allowToggle: allowToggle,
              allowQuickInstall: allowQuickInstall,
              busy: _busyKey == plugins[i].resolvedAppId || _busyKey == 'install:${plugins[i].resolvedAppId}' || _busyKey == 'install:${plugins[i].requirement.role}',
              onInstall: () => _installPlugin(plugins[i]),
              onOpen: () => widget.onOpenProvider(plugins[i].resolvedAppId),
              onToggle: (v) => _toggleDependency(plugins[i], v),
            ),
          ],
        ],
      ),
    );
  }
}
