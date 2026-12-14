import 'package:flutter/material.dart';
import '../../../core/auth/cloud_auth_service.dart';
import '../../../core/market/rule_import_service.dart';
import '../../../domain/models/rule.dart';
import '../../components/tv_focusable_card.dart';
import '../market_page.dart';
import '../sync/cloud_share_drive_page.dart';
import '../sync/lan_sync_subpage.dart';
import 'rule_import_dialog.dart';

/// TV 端专属轻量化导入枢纽：彻底去除粘贴大段 JSON/Base64 与文件选择卡顿，聚焦仓库/局域网/云空间三类遥控器直达路径
class TvRuleImportDialog {
  TvRuleImportDialog._();

  static Future<void> show({
    required BuildContext context,
    required Future<void> Function() onReloadRules,
    ValueChanged<HikerRule>? onOpenRule,
  }) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => _TvRuleImportHubDialog(
        hostContext: context,
        onReloadRules: onReloadRules,
        onOpenRule: onOpenRule,
      ),
    );
  }
}

class _TvRuleImportHubDialog extends StatelessWidget {
  final BuildContext hostContext;
  final Future<void> Function() onReloadRules;
  final ValueChanged<HikerRule>? onOpenRule;

  const _TvRuleImportHubDialog({
    required this.hostContext,
    required this.onReloadRules,
    this.onOpenRule,
  });

  Future<void> _openMarket(BuildContext dialogCtx) async {
    Navigator.of(dialogCtx).pop();
    if (!hostContext.mounted) return;
    final res = await Navigator.of(hostContext).push<dynamic>(
      MaterialPageRoute(builder: (_) => const MarketPage()),
    );
    await onReloadRules();
    RuleImportService.changeNotifier.notifyRuleChanged();
    if (res is HikerRule && hostContext.mounted) {
      onOpenRule?.call(res);
    }
  }

  Future<void> _openLanSync(BuildContext dialogCtx) async {
    Navigator.of(dialogCtx).pop();
    if (!hostContext.mounted) return;
    await Navigator.of(hostContext).push<void>(
      MaterialPageRoute(builder: (_) => const LanSyncSubpage()),
    );
    await onReloadRules();
  }

  Future<void> _openCloudDrive(BuildContext dialogCtx) async {
    Navigator.of(dialogCtx).pop();
    if (!hostContext.mounted) return;
    await Navigator.of(hostContext).push<void>(
      MaterialPageRoute(builder: (_) => const CloudShareDrivePage()),
    );
    await onReloadRules();
  }

  Future<void> _openShortLinkPrompt(BuildContext dialogCtx) async {
    Navigator.of(dialogCtx).pop();
    if (!hostContext.mounted) return;
    final submitted = await showDialog<String>(
      context: hostContext,
      builder: (_) => const _TvShortLinkPromptDialog(),
    );
    if (submitted == null || submitted.isEmpty || !hostContext.mounted) return;
    if (submitted.length > 2048 || submitted.startsWith('{') || submitted.startsWith('[')) {
      ScaffoldMessenger.of(hostContext).showSnackBar(
        const SnackBar(content: Text('TV 端不支持直接粘贴大段 JSON/口令，请改用「局域网推送」或「规则仓库」')),
      );
      return;
    }
    await RuleImportDialog.importRuleFromText(
      context: hostContext,
      rawText: submitted,
      onReloadRules: onReloadRules,
      useAutoGroupRecommendation: true,
      onOpenRule: onOpenRule,
    );
  }

  Widget _buildOptionCard(
    BuildContext context, {
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      scaleMultiplier: 1.02,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.38),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: theme.dividerColor.withOpacity(0.18)),
        ),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: color.withOpacity(0.14),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: color, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(subtitle, style: TextStyle(fontSize: 11.5, color: theme.hintColor)),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: theme.hintColor),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Row(
        children: [
          Icon(Icons.tv_rounded, color: cs.primary),
          const SizedBox(width: 10),
          const Text('TV 端轻量导入规则', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
        ],
      ),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildOptionCard(
                context,
                icon: Icons.cloud_download_outlined,
                color: cs.primary,
                title: '从规则仓库一键导入',
                subtitle: '推荐：遥控器直接浏览并安装/升级社区规则',
                onTap: () => _openMarket(context),
              ),
              const SizedBox(height: 10),
              _buildOptionCard(
                context,
                icon: Icons.wifi_tethering_rounded,
                color: Colors.teal,
                title: '局域网手机 / 电脑推送',
                subtitle: '免输入口令，直接接收手机或电脑发送的规则',
                onTap: () => _openLanSync(context),
              ),
              if (!CloudAuthService.instance.isOfflineOnlyMode) ...[
                const SizedBox(height: 10),
                _buildOptionCard(
                  context,
                  icon: Icons.cloud_done_outlined,
                  color: Colors.indigo,
                  title: '从我的规则云空间导入',
                  subtitle: '登录或输入云空间分享码快速同步规则',
                  onTap: () => _openCloudDrive(context),
                ),
              ],
              const SizedBox(height: 10),
              _buildOptionCard(
                context,
                icon: Icons.link_rounded,
                color: Colors.orange,
                title: '输入短链接 / 云分享码',
                subtitle: '支持 dccloud://、云剪贴板短码或仓库直链（已禁用大段 JSON 粘贴）',
                onTap: () => _openShortLinkPrompt(context),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}

class _TvShortLinkPromptDialog extends StatefulWidget {
  const _TvShortLinkPromptDialog();

  @override
  State<_TvShortLinkPromptDialog> createState() => _TvShortLinkPromptDialogState();
}

class _TvShortLinkPromptDialogState extends State<_TvShortLinkPromptDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('输入云分享码或仓库直链', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
      content: SizedBox(
        width: 420,
        child: TextField(
          controller: _controller,
          autofocus: false,
          maxLines: 1,
          decoration: const InputDecoration(
            hintText: '如 dccloud://...、云6oooole/... 或仓库 index.json 链接',
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('取消')),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          child: const Text('确认'),
        ),
      ],
    );
  }
}
