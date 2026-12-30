import 'package:flutter/material.dart';
import '../../../core/auth/cloud_auth_service.dart';
import '../../../core/database/app_database.dart';
import '../../../core/device/device_profile.dart';
import '../../../domain/models/rule.dart';
import '../../components/guide/developer_manual_page.dart';
import '../../toolkits/widget_repo_hub_page.dart';
import '../market_page.dart';
import '../workbench/code_workbench_page.dart';
import 'col_type_smoke_preview_sheet.dart';
import 'editor/web_editor_access_dialog.dart';
import 'hiker_java_settings.dart';
import 'hiker_rule_editor_page.dart';
import 'secret_space_dialog.dart';

/// 可复用的「更多管理与工具」视图（支持内嵌于侧边栏右栏或底部弹层）。
class RuleManagerMoreToolsView extends StatelessWidget {
  final bool hasRules;
  final bool embedded;
  final bool includeSidebarTools;
  final bool showSecretSpace;
  final bool showSmokeCheck;
  final VoidCallback? onEnterBatchMode;
  final VoidCallback? onHealthCheck;
  final VoidCallback? onManageGroups;
  final VoidCallback? onImportPackageFile;
  final VoidCallback? onScanLocalScripts;
  final VoidCallback? onOpenCloudDrive;
  final VoidCallback? onCreateRule;
  final VoidCallback? onOpenWidgetHub;
  final VoidCallback? onOpenWebIde;
  final VoidCallback? onOpenCodeWorkbench;
  final VoidCallback? onOpenDevManual;

  const RuleManagerMoreToolsView({
    super.key,
    required this.hasRules,
    this.embedded = false,
    this.includeSidebarTools = true,
    this.showSecretSpace = true,
    this.showSmokeCheck = false,
    this.onEnterBatchMode,
    this.onHealthCheck,
    this.onManageGroups,
    this.onImportPackageFile,
    this.onScanLocalScripts,
    this.onOpenCloudDrive,
    this.onCreateRule,
    this.onOpenWidgetHub,
    this.onOpenWebIde,
    this.onOpenCodeWorkbench,
    this.onOpenDevManual,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isTv = DeviceProfile.isTv(context);

    Widget buildTile({
      required IconData icon,
      required String title,
      required String subtitle,
      required VoidCallback onTap,
      Color? accent,
      bool enabled = true,
    }) {
      final tint = accent ?? cs.primary;
      return ListTile(
        enabled: enabled,
        dense: true,
        visualDensity: VisualDensity.compact,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
        leading: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: (enabled ? tint : theme.disabledColor).withOpacity(0.11),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, size: 18, color: enabled ? tint : theme.disabledColor),
        ),
        title: Text(title, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
        subtitle: Text(
          subtitle,
          style: TextStyle(fontSize: 11, color: theme.hintColor),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: Icon(Icons.chevron_right_rounded, size: 17, color: theme.hintColor.withOpacity(0.7)),
        onTap: enabled
            ? () {
                if (!embedded) {
                  Navigator.of(context).pop();
                  WidgetsBinding.instance.addPostFrameCallback((_) => onTap());
                } else {
                  onTap();
                }
              }
            : null,
      );
    }

    Widget sectionLabel(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 2),
          child: Text(
            text,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.4,
              color: theme.hintColor,
            ),
          ),
        );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        sectionLabel(includeSidebarTools ? '整理与导入' : '分组与云端'),
        if (includeSidebarTools)
          buildTile(
            icon: Icons.memory_rounded,
            title: 'JS 执行引擎与兼容',
            subtitle: '切换 Android 原生 Rhino 与纯 QuickJS 垫片模式',
            onTap: () => showHikerJavaSettingsSheet(context),
          ),
        if (onEnterBatchMode != null)
          buildTile(
            icon: Icons.checklist_rounded,
            title: '批量管理',
            subtitle: '多选规则进行批量清理',
            enabled: hasRules,
            onTap: onEnterBatchMode!,
          ),
        if (onHealthCheck != null)
          buildTile(
            icon: Icons.health_and_safety_rounded,
            title: '规则失效检测',
            subtitle: '并发探测规则可用性并一键清理失效源',
            accent: Colors.teal,
            enabled: hasRules,
            onTap: onHealthCheck!,
          ),
        if (onManageGroups != null)
          buildTile(
            icon: Icons.tune_rounded,
            title: '管理分组',
            subtitle: '新建、重命名或整理分组标签',
            onTap: onManageGroups!,
          ),
        if (!isTv && onImportPackageFile != null)
          buildTile(
            icon: Icons.folder_zip_outlined,
            title: '导入文件/备份包',
            subtitle: '支持规则文件、Python 扩展源、小程序包与备份归档',
            onTap: onImportPackageFile!,
          ),
        if (!isTv && onScanLocalScripts != null)
          buildTile(
            icon: Icons.account_tree_outlined,
            title: '扫描本地脚本目录',
            subtitle: '选择目录并发现可导入的脚本规则',
            onTap: onScanLocalScripts!,
          ),
        if (onOpenCloudDrive != null && !CloudAuthService.instance.isOfflineOnlyMode)
          buildTile(
            icon: Icons.cloud_done_outlined,
            title: '我的规则云空间',
            subtitle: '管理与同步 dccloud:// 云端规则',
            onTap: onOpenCloudDrive!,
          ),
        if (includeSidebarTools || !isTv) ...[
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Divider(height: 1),
          ),
          sectionLabel(includeSidebarTools ? (isTv ? '安全与空间' : '创作与开发') : '自检诊断'),
        ],
        if (!isTv) ...[
          if (onCreateRule != null)
            buildTile(
              icon: Icons.edit_note_rounded,
              title: '新建规则',
              subtitle: '打开内置编辑器编写自定义规则',
              accent: cs.secondary,
              onTap: onCreateRule!,
            ),
          if (onOpenWidgetHub != null)
            buildTile(
              icon: Icons.widgets_rounded,
              title: '组件仓库与自定义页面',
              subtitle: '浏览组件扩展与管理自定义视图',
              accent: cs.secondary,
              onTap: onOpenWidgetHub!,
            ),
          if (onOpenWebIde != null)
            buildTile(
              icon: Icons.language_rounded,
              title: '网页规则编辑器 (Web IDE)',
              subtitle: '在浏览器中局域网可视化调试规则',
              accent: cs.secondary,
              onTap: onOpenWebIde!,
            ),
          if (onOpenCodeWorkbench != null)
            buildTile(
              icon: Icons.terminal_rounded,
              title: '代码编译工作台',
              subtitle: '多语言代码调试、运行与编译器环境配置',
              accent: cs.secondary,
              onTap: onOpenCodeWorkbench!,
            ),
          if (onOpenDevManual != null)
            buildTile(
              icon: Icons.menu_book_rounded,
              title: '开发者手册',
              subtitle: '海阔规则与 DSL v1/v2/v3 接口契约速查',
              accent: cs.secondary,
              onTap: onOpenDevManual!,
            ),
          if (!embedded || showSmokeCheck)
            buildTile(
              icon: Icons.shield_outlined,
              title: '沙箱离线自检 (56 种组件)',
              subtitle: '零外网验证组件渲染与秘密空间状态',
              accent: cs.secondary,
              onTap: () => ColTypeSmokePreviewSheet.show(context),
            ),
        ],
        if (includeSidebarTools && showSecretSpace)
          buildTile(
            icon: Icons.lock_outline_rounded,
            title: '秘密空间管理',
            subtitle: '设置访问密码、解锁或隐藏私密规则',
            accent: cs.secondary,
            onTap: () => SecretSpaceDialog.show(context),
          ),
      ],
    );
  }
}

/// 内嵌在负一屏第二栏的「更多」独立工具面板，精简去重后保留高频诊断与创作工具。
class RuleMoreToolsEmbeddedPane extends StatelessWidget {
  final List<HikerRule> rules;
  final VoidCallback onRefreshRules;

  const RuleMoreToolsEmbeddedPane({
    super.key,
    required this.rules,
    required this.onRefreshRules,
  });

  List<String> _collectGroups() {
    final groups = rules
        .map((r) => (r.group ?? '').trim().isEmpty ? '默认' : r.group!.trim())
        .toSet()
        .toList()
      ..sort();
    return groups.isEmpty ? ['默认'] : groups;
  }

  Future<List<String>> _loadAllGroups() async {
    try {
      final dbGroups = await AppDatabase.instance.getAllRuleGroups();
      if (dbGroups.isNotEmpty) return dbGroups;
    } catch (_) {}
    return _collectGroups();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 8),
          child: Row(
            children: [
              Icon(Icons.handyman_outlined, size: 17, color: theme.colorScheme.primary),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  '开发者工作台',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
        Container(
          height: 1,
          color: theme.brightness == Brightness.dark
              ? Colors.white.withOpacity(0.06)
              : Colors.black.withOpacity(0.04),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 16),
            child: RuleManagerMoreToolsView(
              embedded: true,
              hasRules: rules.isNotEmpty,
              showSecretSpace: false,
              showSmokeCheck: true,
              onCreateRule: () async {
                final groups = await _loadAllGroups();
                if (!context.mounted) return;
                await Navigator.of(context)
                    .push(
                      MaterialPageRoute(
                        builder: (_) => HikerRuleEditorPage(availableGroups: groups),
                      ),
                    )
                    .then((_) => onRefreshRules());
              },
              onOpenWidgetHub: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const WidgetRepoHubPage()),
              ),
              onOpenWebIde: () => WebEditorAccessDialog.show(context),
              onOpenCodeWorkbench: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => Scaffold(
                    appBar: AppBar(title: const Text('代码编译工作台')),
                    body: CodeWorkbenchPage(
                      onOpenMarket: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const MarketPage()),
                      ),
                    ),
                  ),
                ),
              ),
              onOpenDevManual: () => DeveloperManualPage.open(context),
            ),
          ),
        ),
      ],
    );
  }
}

/// 管理页「更多工具与管理」自适应抽屉菜单
class RuleManagerMoreSheet {
  RuleManagerMoreSheet._();

  static Future<void> show({
    required BuildContext context,
    required bool hasRules,
    required VoidCallback onManageGroups,
    required VoidCallback onOpenCloudDrive,
    VoidCallback? onEnterBatchMode,
    VoidCallback? onHealthCheck,
    VoidCallback? onImportPackageFile,
    VoidCallback? onScanLocalScripts,
    VoidCallback? onCreateRule,
    VoidCallback? onOpenWidgetHub,
    VoidCallback? onOpenWebIde,
  }) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isWide = MediaQuery.sizeOf(context).width >= 600;
    final screenSize = MediaQuery.sizeOf(context);

    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      constraints: BoxConstraints(
        maxWidth: isWide ? 460 : double.infinity,
        maxHeight: screenSize.height * 0.88,
      ),
      builder: (ctx) => SafeArea(
        child: Container(
          margin: isWide ? const EdgeInsets.only(bottom: 16) : EdgeInsets.zero,
          decoration: BoxDecoration(
            color: cs.surface,
            borderRadius: isWide
                ? BorderRadius.circular(22)
                : const BorderRadius.vertical(top: Radius.circular(22)),
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: theme.dividerColor.withOpacity(0.35),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  child: Row(
                    children: [
                      const Text('更多管理与工具', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                      const Spacer(),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.close_rounded, size: 20),
                        tooltip: '关闭',
                        onPressed: () => Navigator.of(ctx).pop(),
                      ),
                    ],
                  ),
                ),
                RuleManagerMoreToolsView(
                  hasRules: hasRules,
                  includeSidebarTools: false,
                  onEnterBatchMode: onEnterBatchMode,
                  onHealthCheck: onHealthCheck,
                  onManageGroups: onManageGroups,
                  onOpenCloudDrive: onOpenCloudDrive,
                  onImportPackageFile: onImportPackageFile,
                  onScanLocalScripts: onScanLocalScripts,
                  onCreateRule: onCreateRule,
                  onOpenWidgetHub: onOpenWidgetHub,
                  onOpenWebIde: onOpenWebIde,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
