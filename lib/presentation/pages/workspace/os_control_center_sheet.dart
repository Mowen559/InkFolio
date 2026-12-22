import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/config/appearance_config_service.dart';
import '../../../core/device/device_style_profile.dart';
import '../../../core/platform/os_device_controls_bridge.dart';
import '../../../core/platform/os_service_orchestrator.dart';
import '../../../core/platform/os_theme_bridge.dart';
import '../../theme/deep_ui_tokens.dart';
import 'os_file_manager_page.dart';
import 'os_network_diagnostics_sheet.dart';

/// 设置页中的「系统控制中心」入口卡片。
class OsControlCenterTile extends StatelessWidget {
  const OsControlCenterTile({super.key});

  @override
  Widget build(BuildContext context) {
    final tokens = DeepUiTokens.of(context);
    return Card(
      child: ListTile(
        leading: Icon(Icons.tune_rounded, color: tokens.accent),
        title: const Text('系统控制中心', style: TextStyle(fontWeight: FontWeight.w600)),
        subtitle: const Text('音量亮度、文件工作区、网络诊断与本地服务'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => OsControlCenterSheet.show(context),
      ),
    );
  }
}

/// 原生 OS 控制中心面板（音量/亮度、系统色跟随、文件与网络直达，及桌面专属本地服务调度）。
class OsControlCenterSheet extends StatelessWidget {
  final OsDeviceControlsBridge? controlsBridge;
  final OsServiceOrchestrator? serviceOrchestrator;

  const OsControlCenterSheet({
    super.key,
    this.controlsBridge,
    this.serviceOrchestrator,
  });

  static Future<void> show(
    BuildContext context, {
    OsDeviceControlsBridge? controlsBridge,
    OsServiceOrchestrator? serviceOrchestrator,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => OsControlCenterSheet(
        controlsBridge: controlsBridge,
        serviceOrchestrator: serviceOrchestrator,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = DeepUiTokens.of(context);
    final profile = tokens.styleProfile;
    final controls = controlsBridge ?? OsDeviceControlsBridge.instance;
    final services = serviceOrchestrator ?? OsServiceOrchestrator.instance;
    final appearance = AppearanceConfigService.instance;

    return AnimatedBuilder(
      animation: Listenable.merge([controls, services, appearance]),
      builder: (context, _) {
        final serviceList = services.snapshot(profile: profile);
        return Container(
          key: const ValueKey('os_control_center_sheet'),
          margin: const EdgeInsets.all(12),
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          decoration: BoxDecoration(
            color: tokens.surfaceElevated,
            borderRadius: BorderRadius.circular(tokens.radiusCard),
            border: Border.all(color: tokens.borderSubtle),
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(Icons.tune_rounded, color: tokens.accent, size: 21),
                    const SizedBox(width: 8),
                    const Expanded(child: Text('控制中心', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700))),
                    FilterChip(
                      key: const ValueKey('cc_follow_os_accent'),
                      label: const Text('跟随系统色', style: TextStyle(fontSize: 12)),
                      selected: appearance.followOsAccent,
                      onSelected: (v) async {
                        final osColor = v ? await OsThemeBridge.instance.readOsAccentColor() : null;
                        await appearance.setFollowOsAccent(v, resolvedOsAccent: osColor);
                      },
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded, size: 20),
                      tooltip: '关闭',
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                _buildSliderRow(
                  key: const ValueKey('cc_volume_slider'),
                  tokens: tokens,
                  icon: controls.isMuted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                  label: controls.isSystemVolumeSupported ? '音量' : '媒体音量',
                  value: controls.volume,
                  onIconTap: () => unawaited(controls.toggleMute()),
                  onChanged: (v) => controls.setVolume(v),
                ),
                _buildSliderRow(
                  key: const ValueKey('cc_brightness_slider'),
                  tokens: tokens,
                  icon: Icons.brightness_6_rounded,
                  label: controls.isHardwareBrightnessSupported ? '亮度' : '护眼调光',
                  value: controls.brightness,
                  onChanged: (v) => unawaited(controls.setBrightness(v)),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const ValueKey('cc_open_files_btn'),
                        onPressed: () {
                          Navigator.of(context).pop();
                          Navigator.of(context).push(MaterialPageRoute(builder: (_) => const OsFileManagerPage()));
                        },
                        icon: const Icon(Icons.folder_open_rounded, size: 17),
                        label: const Text('文件管理'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const ValueKey('cc_open_network_btn'),
                        onPressed: () => unawaited(OsNetworkDiagnosticsSheet.show(context)),
                        icon: const Icon(Icons.network_check_rounded, size: 17),
                        label: const Text('网络诊断'),
                      ),
                    ),
                  ],
                ),
                if (profile.isDesktop && serviceList.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text('本地服务', key: const ValueKey('cc_desktop_services_title'), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: tokens.textSecondary)),
                  const SizedBox(height: 8),
                  for (final svc in serviceList) _buildServiceTile(tokens, profile, services, svc),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildSliderRow({
    required Key key,
    required DeepUiTokens tokens,
    required IconData icon,
    required String label,
    required double value,
    VoidCallback? onIconTap,
    required ValueChanged<double> onChanged,
  }) {
    return Row(
      children: [
        IconButton(onPressed: onIconTap, icon: Icon(icon, size: 20, color: tokens.accent)),
        SizedBox(
          width: 62,
          child: Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: tokens.textPrimary)),
        ),
        Expanded(
          child: Slider.adaptive(
            key: key,
            value: value.clamp(0.0, 1.0),
            activeColor: tokens.accent,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 38,
          child: Text('${(value * 100).round()}%', textAlign: TextAlign.end, style: TextStyle(fontSize: 11.5, color: tokens.textMuted)),
        ),
      ],
    );
  }

  Widget _buildServiceTile(
    DeepUiTokens tokens,
    DeviceStyleProfile profile,
    OsServiceOrchestrator orchestrator,
    OsLocalServiceStatus svc,
  ) {
    return Container(
      key: ValueKey('cc_service_${svc.id}'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: tokens.surfaceSubtle,
        borderRadius: BorderRadius.circular(tokens.radiusSm),
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: svc.running ? const Color(0xFF10B981) : tokens.textMuted,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(svc.label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: tokens.textPrimary)),
                Text(
                  svc.lastError ?? (svc.running ? '运行中 · 端口 ${svc.port ?? "-"}' : '未启动'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: svc.lastError != null ? Colors.redAccent : tokens.textMuted),
                ),
              ],
            ),
          ),
          Switch.adaptive(
            key: ValueKey('cc_service_switch_${svc.id}'),
            value: svc.running,
            activeColor: tokens.accent,
            onChanged: (next) => unawaited(orchestrator.setServiceRunning(svc.id, next, profile: profile)),
          ),
        ],
      ),
    );
  }
}
