import 'package:flutter/material.dart';
import '../../../core/player/desktop_lyric_controller.dart';

/// 桌面悬浮歌词外观与锁定设置底部/居中弹层
class DesktopLyricSettingsSheet extends StatelessWidget {
  const DesktopLyricSettingsSheet({super.key});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: const DesktopLyricSettingsSheet(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ctrl = DesktopLyricController.instance;
    return ListenableBuilder(
      listenable: ctrl,
      builder: (context, _) {
        final prefs = ctrl.prefs;
        return Container(
          decoration: BoxDecoration(
            color: theme.colorScheme.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
          ),
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.subtitles_rounded, color: theme.colorScheme.primary, size: 20),
                  const SizedBox(width: 8),
                  const Text('桌面悬浮歌词设置', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('开启桌面悬浮歌词', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                subtitle: const Text('独立置顶透明歌词条，后台播放时也可查看', style: TextStyle(fontSize: 12)),
                value: prefs.enabled,
                onChanged: ctrl.setEnabled,
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('锁定位置（鼠标穿透）', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                subtitle: const Text('开启后点击可直接穿透到底层窗口，可在此处随时解锁', style: TextStyle(fontSize: 12)),
                value: prefs.locked,
                onChanged: prefs.enabled ? ctrl.setLocked : null,
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  const Text('字体大小', style: TextStyle(fontSize: 13)),
                  const Spacer(),
                  Text('${prefs.fontSize.round()} px', style: TextStyle(color: theme.colorScheme.primary)),
                ],
              ),
              Slider(
                min: 16,
                max: 36,
                divisions: 20,
                value: prefs.fontSize,
                onChanged: (v) => ctrl.updateAppearance(fontSize: v),
              ),
              Row(
                children: [
                  const Text('背景透明度', style: TextStyle(fontSize: 13)),
                  const Spacer(),
                  Text('${(prefs.opacity * 100).round()}%', style: TextStyle(color: theme.colorScheme.primary)),
                ],
              ),
              Slider(
                min: 0.35,
                max: 1.0,
                divisions: 13,
                value: prefs.opacity,
                onChanged: (v) => ctrl.updateAppearance(opacity: v),
              ),
            ],
          ),
        );
      },
    );
  }
}
