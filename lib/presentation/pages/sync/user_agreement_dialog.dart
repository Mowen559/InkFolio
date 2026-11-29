import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/config/app_settings.dart';
import '../../../core/config/user_agreement_content.dart';

/// 设置页「用户协议与免责声明」详情弹窗
class UserAgreementDialog extends StatelessWidget {
  const UserAgreementDialog({super.key});

  static Future<void> show(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (_) => const UserAgreementDialog(),
    );
  }

  String _formatAcceptedTime(String rawIso) {
    if (rawIso.trim().isEmpty) return '当前会话未记录时间';
    final dt = DateTime.tryParse(rawIso);
    if (dt == null) return rawIso;
    final local = dt.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
  }

  void _copyAgreement(BuildContext context) {
    Clipboard.setData(ClipboardData(text: UserAgreementContent.toPlainText()));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('已复制用户协议全文到剪贴板'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final settings = AppSettings.instance;
    final accepted = settings.hasAcceptedUserAgreement;

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
      contentPadding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: theme.colorScheme.primary.withAlpha(isDark ? 50 : 25),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(Icons.description_outlined, color: theme.colorScheme.primary, size: 22),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Text(
              UserAgreementContent.title,
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 500,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildStatusBanner(theme, isDark, accepted, settings.acceptedUserAgreementAt),
              const SizedBox(height: 14),
              Text(
                UserAgreementContent.summary,
                style: TextStyle(fontSize: 13, height: 1.5, color: theme.colorScheme.onSurface.withAlpha(220)),
              ),
              const SizedBox(height: 12),
              ...UserAgreementContent.sections.map((section) => Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          section.title,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.bold,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          section.body,
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.55,
                            color: theme.colorScheme.onSurface.withAlpha(185),
                          ),
                        ),
                      ],
                    ),
                  )),
            ],
          ),
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      actions: [
        TextButton.icon(
          onPressed: () => _copyAgreement(context),
          icon: const Icon(Icons.copy, size: 16),
          label: const Text('复制协议'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('我已了解'),
        ),
      ],
    );
  }

  Widget _buildStatusBanner(ThemeData theme, bool isDark, bool accepted, String acceptedAt) {
    final badgeColor = accepted ? Colors.teal : Colors.amber.shade800;
    final statusLabel = accepted
        ? '已同意 v${UserAgreementContent.version} · ${_formatAcceptedTime(acceptedAt)}'
        : '当前版本 v${UserAgreementContent.version}（更新日期 ${UserAgreementContent.effectiveDate}）';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: badgeColor.withAlpha(isDark ? 36 : 18),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: badgeColor.withAlpha(isDark ? 90 : 55)),
      ),
      child: Row(
        children: [
          Icon(accepted ? Icons.verified_outlined : Icons.info_outline, size: 18, color: badgeColor),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              statusLabel,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: theme.colorScheme.onSurface.withAlpha(210)),
            ),
          ),
        ],
      ),
    );
  }
}
