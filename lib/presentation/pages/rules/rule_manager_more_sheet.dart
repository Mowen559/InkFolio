import 'package:flutter/material.dart';
import '../../../core/device/device_profile.dart';
import 'col_type_smoke_preview_sheet.dart';
import 'secret_space_dialog.dart';
import 'hiker_java_settings.dart';

/// 管理页「更多工具与管理」自适应抽屉菜单
///
/// 将原本堆积在 AppBar 顶部的低频与开发者功能收口为清晰的两组入口，
/// 彻底消除移动端窄屏顶栏图标拥挤与误触问题。
class RuleManagerMoreSheet {
  RuleManagerMoreSheet._();

  static Future<void> show({
    required BuildContext context,
    required bool hasRules,
    required VoidCallback onEnterBatchMode,
    VoidCallback? onHealthCheck,
    required VoidCallback onManageGroups,
    required VoidCallback onImportPackageFile,
    required VoidCallback onOpenCloudDrive,
    required VoidCallback onCreateRule,
    required VoidCallback onOpenWidgetHub,
    required VoidCallback onOpenWebIde,
  }) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isWide = MediaQuery.sizeOf(context).width >= 600;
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
        title: Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
        subtitle: Text(
          subtitle,
          style: TextStyle(fontSize: 11.5, color: theme.hintColor),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: Icon(Icons.chevron_right_rounded, size: 17, color: theme.hintColor.withOpacity(0.7)),
        onTap: enabled
            ? () {
                Navigator.of(context).pop();
                onTap();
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
                sectionLabel('整理与导入'),
                if (!isTv)
                  buildTile(icon: Icons.settings_ethernet, title: 'Java 兼容设置', subtitle: '原生调用增强', onTap: () => showModalBottomSheet(context: context, builder: (_) => const HikerJavaSettings())),
                buildTile(
                  icon: Icons.checklist_rounded,
                  title: '批量管理',
                  subtitle: '多选规则进行批量清理',
                  enabled: hasRules,
                  onTap: onEnterBatchMode,
                ),
                if (onHealthCheck != null)
                  buildTile(
                    icon: Icons.health_and_safety_rounded,
                    title: '规则失效检测',
                    subtitle: '并发探测规则可用性并一键清理失效源',
                    accent: Colors.teal,
                    enabled: hasRules,
                    onTap: onHealthCheck,
                  ),
                buildTile(
                  icon: Icons.tune_rounded,
                  title: '管理分组',
                  subtitle: '新建、重命名或整理分组标签',
                  onTap: onManageGroups,
                ),
                if (!isTv)
                  buildTile(
                    icon: Icons.folder_zip_outlined,
                    title: '导入本地压缩包',
                    subtitle: '支持 .hkzip 小程序包与海阔备份归档',
                    onTap: onImportPackageFile,
                  ),
                buildTile(
                  icon: Icons.cloud_done_outlined,
                  title: '我的规则云空间',
                  subtitle: '管理与同步 dccloud:// 云端规则',
                  onTap: onOpenCloudDrive,
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  child: Divider(height: 1),
                ),
                sectionLabel(isTv ? '安全与空间' : '创作与开发'),
                if (!isTv) ...[
                  buildTile(
                    icon: Icons.edit_note_rounded,
                    title: '新建规则',
                    subtitle: '打开内置编辑器编写自定义规则',
                    accent: cs.secondary,
                    onTap: onCreateRule,
                  ),
                  buildTile(
                    icon: Icons.widgets_rounded,
                    title: '组件仓库与自定义页面',
                    subtitle: '浏览组件扩展与管理自定义视图',
                    accent: cs.secondary,
                    onTap: onOpenWidgetHub,
                  ),
                  buildTile(
                    icon: Icons.language_rounded,
                    title: '网页规则编辑器 (Web IDE)',
                    subtitle: '在浏览器中局域网可视化调试规则',
                    accent: cs.secondary,
                    onTap: onOpenWebIde,
                  ),
                  buildTile(
                    icon: Icons.shield_outlined,
                    title: '沙箱离线自检 (56 种组件)',
                    subtitle: '零外网验证组件渲染与秘密空间状态',
                    accent: cs.secondary,
                    onTap: () => ColTypeSmokePreviewSheet.show(context),
                  ),
                ],
                buildTile(
                  icon: Icons.lock_outline_rounded,
                  title: '秘密空间管理',
                  subtitle: '设置访问密码、解锁或隐藏私密规则',
                  accent: cs.secondary,
                  onTap: () => SecretSpaceDialog.show(context),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
