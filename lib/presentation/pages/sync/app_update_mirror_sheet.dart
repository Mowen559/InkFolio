import 'package:flutter/material.dart';
import '../../../core/config/app_settings.dart';
import '../../../core/updater/app_update_service.dart';
import '../../../core/updater/release_mirror.dart';

/// GitHub 下载加速镜像选择与实时测速弹窗
class AppUpdateMirrorSheet extends StatefulWidget {
  const AppUpdateMirrorSheet({super.key});

  static Future<String?> show(BuildContext context) {
    return showDialog<String>(
      context: context,
      builder: (_) => const AppUpdateMirrorSheet(),
    );
  }

  @override
  State<AppUpdateMirrorSheet> createState() => _AppUpdateMirrorSheetState();
}

class _AppUpdateMirrorSheetState extends State<AppUpdateMirrorSheet> {
  final TextEditingController _customCtrl = TextEditingController();
  bool _probing = false;
  Map<String, MirrorProbeResult> _probeResults = {};

  @override
  void initState() {
    super.initState();
    final cur = AppSettings.instance.updateMirrorPrefix;
    final isPreset = ReleaseMirror.presets.any((p) => ReleaseMirror.normalizePrefix(p.prefix) == cur);
    if (!isPreset && cur.isNotEmpty) {
      _customCtrl.text = cur;
    }
  }

  @override
  void dispose() {
    _customCtrl.dispose();
    super.dispose();
  }

  Future<void> _probeAll({bool autoSelectFastest = false}) async {
    if (_probing) return;
    setState(() => _probing = true);
    try {
      final extra = _customCtrl.text.trim().isNotEmpty
          ? [
              ReleaseMirrorPreset(
                id: 'custom',
                name: '自定义镜像',
                prefix: ReleaseMirror.normalizePrefix(_customCtrl.text),
                description: '用户手动配置的加速前缀',
              ),
            ]
          : const <ReleaseMirrorPreset>[];
      final results = await ReleaseMirror.probeAll(AppUpdateService.instance.dio, extraPresets: extra);
      if (!mounted) return;
      setState(() {
        _probeResults = {for (final r in results) r.preset.id: r};
      });
      if (autoSelectFastest) {
        final fastest = results.where((r) => r.ok).firstOrNull;
        if (fastest != null) {
          await AppSettings.instance.setUpdateMirrorPrefix(fastest.preset.prefix);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('已自动选用最快节点：${fastest.preset.name} (${fastest.latencyMs} ms)'),
                duration: const Duration(seconds: 2),
              ),
            );
          }
        }
      }
    } finally {
      if (mounted) setState(() => _probing = false);
    }
  }

  Future<void> _selectPrefix(String prefix) async {
    await AppSettings.instance.setUpdateMirrorPrefix(prefix);
    if (mounted) Navigator.pop(context, AppSettings.instance.updateMirrorPrefix);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final current = AppSettings.instance.updateMirrorPrefix;

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: Row(
        children: [
          Icon(Icons.speed_rounded, color: theme.colorScheme.primary),
          const SizedBox(width: 10),
          const Expanded(child: Text('下载加速镜像节点', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold))),
          FilledButton.tonalIcon(
            onPressed: _probing ? null : () => _probeAll(autoSelectFastest: true),
            icon: _probing
                ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.bolt_rounded, size: 16),
            label: Text(_probing ? '测速中...' : '一键测速优选', style: const TextStyle(fontSize: 12)),
          ),
        ],
      ),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ...ReleaseMirror.presets.map((p) => _buildPresetTile(theme, isDark, p, current)),
              const SizedBox(height: 10),
              _buildCustomInput(theme),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('关闭')),
      ],
    );
  }

  Widget _buildPresetTile(ThemeData theme, bool isDark, ReleaseMirrorPreset preset, String current) {
    final norm = ReleaseMirror.normalizePrefix(preset.prefix);
    final selected = norm == current;
    final probe = _probeResults[preset.id];

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: selected
            ? theme.colorScheme.primary.withAlpha(isDark ? 45 : 20)
            : (isDark ? Colors.white.withAlpha(8) : Colors.black.withAlpha(6)),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: selected ? theme.colorScheme.primary : Colors.transparent,
          width: 1.5,
        ),
      ),
      child: ListTile(
        dense: true,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        onTap: () => _selectPrefix(preset.prefix),
        leading: Icon(
          selected ? Icons.radio_button_checked : Icons.radio_button_off,
          color: selected ? theme.colorScheme.primary : theme.hintColor,
        ),
        title: Row(
          children: [
            Flexible(child: Text(preset.name, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600))),
            if (preset.isRecommended) ...[
              const SizedBox(width: 6),
              _tag(theme, '推荐', Colors.teal),
            ],
            if (probe != null) ...[
              const SizedBox(width: 6),
              _tag(
                theme,
                probe.ok ? '${probe.latencyMs} ms' : (probe.error ?? '不可用'),
                probe.ok ? Colors.green : Colors.redAccent,
              ),
            ],
          ],
        ),
        subtitle: Text(preset.description, style: TextStyle(fontSize: 11.5, color: theme.hintColor)),
      ),
    );
  }

  Widget _buildCustomInput(ThemeData theme) {
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: _customCtrl,
            style: const TextStyle(fontSize: 12.5),
            decoration: const InputDecoration(
              labelText: '自定义加速前缀 (选填)',
              hintText: '例如 https://your-gh-proxy.example/',
              isDense: true,
              border: OutlineInputBorder(),
            ),
          ),
        ),
        const SizedBox(width: 8),
        FilledButton(
          onPressed: () {
            final text = _customCtrl.text.trim();
            if (text.isNotEmpty) _selectPrefix(text);
          },
          child: const Text('使用'),
        ),
      ],
    );
  }

  Widget _tag(ThemeData theme, String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withAlpha(24),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(label, style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: color)),
    );
  }
}
