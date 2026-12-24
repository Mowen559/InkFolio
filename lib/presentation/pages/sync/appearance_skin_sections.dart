import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/config/appearance_config_service.dart';
import '../../../core/platform/os_theme_bridge.dart';
import '../../../core/theme/dcskin_adapter.dart';
import '../../components/tv_focusable_card.dart';
import 'installed_skins_section.dart';

/// 展示 `.dcskin` 2.0 本地皮肤预览并由用户显式确认应用（供面板导入与 `OsFileOpenCoordinator` 共用）。
Future<bool> showDcSkinPreviewAndConfirmDialog(
  BuildContext context, {
  required String rawJson,
  String? fileName,
  AppearanceConfigService? service,
}) async {
  final target = service ?? AppearanceConfigService.instance;
  final pkg = DcSkinAdapter.importFromJson(rawJson);
  if (pkg == null) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('皮肤格式无效，已拦截加载')),
      );
    }
    return false;
  }
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      return AlertDialog(
        title: Row(
          children: [
            Container(
              width: 18,
              height: 18,
              decoration: BoxDecoration(color: pkg.primaryColor, shape: BoxShape.circle),
            ),
            const SizedBox(width: 10),
            Expanded(child: Text(pkg.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (pkg.tagline != null && pkg.tagline!.isNotEmpty)
              Text(pkg.tagline!, style: TextStyle(fontSize: 12, color: theme.hintColor)),
            if (fileName != null && fileName.isNotEmpty)
              Text(fileName, style: TextStyle(fontSize: 11, color: theme.hintColor)),
            if (pkg.palettes != null) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  _MiniPaletteStrip(label: '亮', tone: pkg.palettes!.light),
                  const SizedBox(width: 8),
                  _MiniPaletteStrip(label: '暗', tone: pkg.palettes!.dark),
                ],
              ),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _SkinTag('材质 · ${_surfaceLabel(pkg.surfaceMode)}'),
                _SkinTag('质感 · ${_controlLabel(pkg.controlStyle)}'),
                _SkinTag('密度 · ${_densityLabel(pkg.density)}'),
                _SkinTag('不透明 · ${(pkg.surfaceOpacity * 100).round()}%'),
                if (pkg.palettes != null) const _SkinTag('双模全色阶'),
                if (pkg.fxConfig != null) _SkinTag('粒子 · ${pkg.fxConfig!.shape}'),
              ],
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('应用皮肤')),
        ],
      );
    },
  );
  if (confirmed != true) return false;
  final applied = await target.applyDcSkinJson(rawJson);
  if (applied != null && context.mounted) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text('已应用皮肤：${applied.name}')),
    );
  }
  return applied != null;
}

/// 4+3 本地皮肤引擎区块（17 套色盘 / 三态材质 / 密度 / 质感 / `.dcskin` I/O）
class AppearanceSkinSections extends StatelessWidget {
  final AppearanceConfigService service;

  const AppearanceSkinSections({super.key, required this.service});

  Future<void> _importDcSkin(BuildContext context) async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['dcskin', 'json'],
      allowMultiple: false,
      dialogTitle: '导入本地皮肤',
    );
    final path = picked?.files.singleOrNull?.path?.trim() ?? '';
    if (path.isEmpty) return;
    final raw = await File(path).readAsString();
    if (!context.mounted) return;
    await showDcSkinPreviewAndConfirmDialog(context, rawJson: raw, fileName: path.split(Platform.pathSeparator).last, service: service);
  }

  Future<void> _exportDcSkin(BuildContext context) async {
    final json = service.exportDcSkinJson(name: '${service.accentLabel}皮肤');
    try {
      final outPath = await FilePicker.saveFile(
        dialogTitle: '导出本地皮肤',
        fileName: 'deepcloud-${service.skinId}.dcskin',
        type: FileType.custom,
        allowedExtensions: const ['dcskin'],
      );
      if (outPath != null && outPath.trim().isNotEmpty) {
        await File(outPath).writeAsString(json);
        if (context.mounted) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('皮肤已导出')));
        }
        return;
      }
    } catch (_) {}
    await Clipboard.setData(ClipboardData(text: json));
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('皮肤配置已复制')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = service.accentColor;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _title(theme, '表面材质'),
        const SizedBox(height: 8),
        Row(
          children: [
            _pill(theme, accent, '纯色', service.surfaceMode == 'solid', () => service.setSurfaceMode('solid')),
            const SizedBox(width: 8),
            _pill(theme, accent, '液态玻璃材质', service.surfaceMode == 'glass', () => service.setSurfaceMode('glass')),
            const SizedBox(width: 8),
            _pill(theme, accent, '通透', service.surfaceMode == 'transparent', () => service.setSurfaceMode('transparent')),
          ],
        ),
        if (service.surfaceMode != 'solid') ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Text('面板不透明度 · ${(service.surfaceOpacity * 100).round()}%', style: TextStyle(fontSize: 12, color: theme.hintColor)),
              const Spacer(),
              if (service.pureTextGuard)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(color: accent.withOpacity(0.14), borderRadius: BorderRadius.circular(99)),
                  child: Text('文字对比保护', style: TextStyle(fontSize: 11, color: accent, fontWeight: FontWeight.w600)),
                ),
            ],
          ),
          Slider.adaptive(
            value: service.surfaceOpacity.clamp(0.20, 0.95),
            min: 0.20,
            max: 0.95,
            divisions: 15,
            activeColor: accent,
            onChanged: service.setSurfaceOpacity,
          ),
        ],
        const SizedBox(height: 12),
        _title(theme, '布局密度'),
        const SizedBox(height: 8),
        Row(
          children: [
            for (final item in const [('auto', '自动'), ('compact', '紧凑'), ('default', '标准'), ('comfortable', '宽松')]) ...[
              if (item.$1 != 'auto') const SizedBox(width: 6),
              _pill(theme, accent, item.$2, service.density == item.$1, () => service.setDensity(item.$1)),
            ],
          ],
        ),
        const SizedBox(height: 14),
        _title(theme, '控件质感'),
        const SizedBox(height: 8),
        Row(
          children: [
            for (final item in const [('flat', '扁平'), ('glass', '微透'), ('glow', '光效')]) ...[
              if (item.$1 != 'flat') const SizedBox(width: 8),
              _pill(theme, accent, item.$2, service.controlStyle == item.$1, () => service.setControlStyle(item.$1)),
            ],
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(child: _title(theme, '跟随系统色')),
            Switch.adaptive(
              key: const ValueKey('follow_os_accent_switch'),
              value: service.followOsAccent,
              activeColor: accent,
              onChanged: (val) async {
                final osColor = val ? await OsThemeBridge.instance.readOsAccentColor() : null;
                await service.setFollowOsAccent(val, resolvedOsAccent: osColor);
              },
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _importDcSkin(context),
                icon: const Icon(Icons.file_open_rounded, size: 17),
                label: const Text('导入皮肤'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _exportDcSkin(context),
                icon: const Icon(Icons.ios_share_rounded, size: 17),
                label: const Text('导出皮肤'),
              ),
            ),
          ],
        ),
        InstalledSkinsSection(service: service),
      ],
    );
  }

  Widget _title(ThemeData theme, String label) =>
      Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: theme.hintColor));

  Widget _pill(ThemeData theme, Color accent, String label, bool selected, VoidCallback onTap) {
    return Expanded(
      child: TvFocusable(
        borderRadius: BorderRadius.circular(12),
        scaleMultiplier: 1.03,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? accent.withOpacity(0.14) : theme.cardColor,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: selected ? accent : theme.dividerColor, width: selected ? 1.5 : 0.8),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12.5, fontWeight: selected ? FontWeight.w700 : FontWeight.w500, color: selected ? accent : theme.colorScheme.onSurface),
          ),
        ),
      ),
    );
  }
}

class _SkinTag extends StatelessWidget {
  final String text;
  const _SkinTag(this.text);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(8)),
      child: Text(text, style: const TextStyle(fontSize: 12)),
    );
  }
}

class _MiniPaletteStrip extends StatelessWidget {
  final String label;
  final dynamic tone;
  const _MiniPaletteStrip({required this.label, required this.tone});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: tone.bg as Color,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: tone.borderSubtle as Color, width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: TextStyle(fontSize: 11, color: tone.textPrimary as Color)),
          const SizedBox(width: 5),
          CircleAvatar(radius: 5, backgroundColor: tone.primary as Color),
          const SizedBox(width: 3),
          CircleAvatar(radius: 5, backgroundColor: tone.secondary as Color),
        ],
      ),
    );
  }
}

String _surfaceLabel(String mode) => switch (mode) { 'glass' => '液态玻璃', 'transparent' => '通透', _ => '纯色' };
String _controlLabel(String style) => switch (style) { 'glass' => '微透', 'glow' => '光效', _ => '扁平' };
String _densityLabel(String d) => switch (d) { 'compact' => '紧凑', 'comfortable' => '宽松', 'default' => '标准', _ => '自动' };
