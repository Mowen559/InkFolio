import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/device/app_device_info_service.dart';
import '../../../core/device/device_profile.dart';
import 'app_update_dialog.dart';
import 'post_update_changelog_dialog.dart';

/// 应用与系统硬件诊断信息弹窗 (AppInfoDialog)
class AppInfoDialog extends StatefulWidget {
  const AppInfoDialog({super.key});

  static Future<void> show(BuildContext context) {
    return showDialog(
      context: context,
      builder: (_) => const AppInfoDialog(),
    );
  }

  @override
  State<AppInfoDialog> createState() => _AppInfoDialogState();
}

class _AppInfoDialogState extends State<AppInfoDialog> {
  AppDeviceInfo? _info;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final data = await AppDeviceInfoService.instance.getDeviceInfo();
    if (mounted) {
      setState(() {
        _info = data;
        _loading = false;
      });
    }
  }

  void _copyAll() {
    if (_info == null) return;
    Clipboard.setData(ClipboardData(text: _info!.diagnosticText));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('已成功复制应用与设备信息到剪贴板'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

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
            child: Icon(Icons.info_outline, color: theme.colorScheme.primary, size: 22),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Text(
              '应用与设备信息',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 440,
        child: _loading
            ? const SizedBox(
                height: 180,
                child: Center(child: CircularProgressIndicator(strokeWidth: 2.5)),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildHeaderBadge(theme, isDark),
                  const SizedBox(height: 14),
                  _buildInfoRow('应用版本', _info!.clientVersion),
                  _buildInfoRow('包名标识', _info!.packageName),
                  _buildInfoRow('操作系统', '${_info!.osName} ${_info!.osVersion}'),
                  _buildInfoRow('手机品牌', _info!.deviceBrand),
                  _buildInfoRow('硬件型号', _info!.deviceModel),
                  _buildInfoRow('芯片架构', _info!.architecture),
                  _buildInfoRow('设备性质', _info!.isPhysicalDevice ? '物理真机' : '仿真器 / 虚拟机'),
                  _buildInfoRow('形态判定', DeviceProfile.describeFormFactor(context)),
                ],
              ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      actions: [
        TextButton.icon(
          onPressed: () {
            Navigator.pop(context);
            PostUpdateChangelogDialog.show(context, clientVersion: _info?.clientVersion);
          },
          icon: const Icon(Icons.new_releases_outlined, size: 16),
          label: const Text('更新日志'),
        ),
        TextButton.icon(
          onPressed: () {
            Navigator.pop(context);
            AppUpdateDialog.show(context);
          },
          icon: const Icon(Icons.system_update_rounded, size: 16),
          label: const Text('检查更新'),
        ),
        TextButton.icon(
          onPressed: _loading ? null : _copyAll,
          icon: const Icon(Icons.copy, size: 16),
          label: const Text('复制全部'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('完成'),
        ),
      ],
    );
  }

  Widget _buildHeaderBadge(ThemeData theme, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: isDark ? Colors.blue.withAlpha(25) : Colors.blue.withAlpha(15),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? Colors.blue.withAlpha(60) : Colors.blue.withAlpha(40),
        ),
      ),
      child: Row(
        children: [
          Icon(Icons.verified_outlined, size: 20, color: theme.colorScheme.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '${_info!.appName} 官方客户端 · 纯白盒中立沙箱',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: theme.colorScheme.onSurface.withAlpha(200),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInfoRow(String label, String value) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4.5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 72,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                color: theme.colorScheme.onSurface.withAlpha(140),
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: theme.colorScheme.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
