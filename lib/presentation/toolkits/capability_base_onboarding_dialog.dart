import 'package:flutter/material.dart';
import '../../core/toolkits/capability_base_onboarding_service.dart';
import '../../core/toolkits/local_resource_import_service.dart';
import '../../core/toolkits/runtime_env_models.dart';
import '../../core/workbench/code_environment_config.dart';
import '../../domain/models/rule.dart';
import '../pages/workbench/code_env_config_dialog.dart';
import 'capability_base_opener.dart';
import 'platform_capability_matrix_sheet.dart';

/// 能力底座启用后三步引导向导：1.环境就绪确认 -> 2.外部源导入/仓库指引 -> 3.进入工作台
class CapabilityBaseOnboardingDialog extends StatefulWidget {
  final String capabilityKey;
  final String title;
  final List<String> roles;
  final HikerRule? rule;
  final Future<RuntimeEnvReport> Function()? probeEnvOverride;
  final Future<LocalResourceImportSummary?> Function()? pickFilesOverride;
  final Future<LocalResourceImportSummary?> Function()? pickDirOverride;
  final VoidCallback? onOpenMarket;
  final VoidCallback? onOpenWorkbench;

  const CapabilityBaseOnboardingDialog({
    super.key,
    required this.capabilityKey,
    required this.title,
    this.roles = const [],
    this.rule,
    this.probeEnvOverride,
    this.pickFilesOverride,
    this.pickDirOverride,
    this.onOpenMarket,
    this.onOpenWorkbench,
  });

  static Future<bool?> show(
    BuildContext context, {
    required String capabilityKey,
    required String title,
    List<String> roles = const [],
    HikerRule? rule,
    VoidCallback? onOpenMarket,
    VoidCallback? onOpenWorkbench,
  }) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => CapabilityBaseOnboardingDialog(
        capabilityKey: capabilityKey,
        title: title,
        roles: roles,
        rule: rule,
        onOpenMarket: onOpenMarket,
        onOpenWorkbench: onOpenWorkbench,
      ),
    );
  }

  @override
  State<CapabilityBaseOnboardingDialog> createState() => _CapabilityBaseOnboardingDialogState();
}

class _CapabilityBaseOnboardingDialogState extends State<CapabilityBaseOnboardingDialog> {
  static const List<String> _stepTitles = ['环境确认', '导入外部源', '进入体验'];

  int _step = 0;
  bool _probing = true;
  bool _suppressAutoPrompt = true;
  RuntimeEnvReport? _envReport;
  int _importedCount = 0;
  String _importMessage = '';

  @override
  void initState() {
    super.initState();
    _runEnvProbe();
  }

  Future<void> _runEnvProbe() async {
    setState(() => _probing = true);
    try {
      final report = await CapabilityBaseOnboardingService.instance.probeRuntimeSummary(
        overrideProbe: widget.probeEnvOverride,
      );
      if (mounted) setState(() => _envReport = report);
    } catch (_) {
    } finally {
      if (mounted) setState(() => _probing = false);
    }
  }

  Future<void> _openEnvConfig() async {
    final cfg = await CodeEnvironmentConfig.load();
    final probes = await CodeEnvironmentProbe.probeAll(cfg);
    if (!mounted) return;
    final updated = await CodeEnvConfigDialog.show(context, current: cfg, probes: probes);
    if (updated != null && mounted) {
      await CodeEnvironmentConfig.save(updated);
      await _runEnvProbe();
    }
  }

  Future<void> _importLocalFiles() async {
    final res = await (widget.pickFilesOverride ?? LocalResourceImportService.pickAndImportFiles)();
    if (!mounted || res == null) return;
    setState(() {
      _importedCount += res.totalCount;
      _importMessage = res.describe();
    });
  }

  Future<void> _importLocalDir() async {
    final res = await (widget.pickDirOverride ?? LocalResourceImportService.pickAndImportDirectory)();
    if (!mounted || res == null) return;
    setState(() {
      _importedCount += res.totalCount;
      _importMessage = res.describe();
    });
  }

  Future<void> _finish({required bool skipped, required bool openWorkbench}) async {
    if (skipped || _suppressAutoPrompt) {
      await CapabilityBaseOnboardingService.instance.markOnboarded(
        widget.capabilityKey,
        skipped: skipped,
      );
    }
    if (!mounted) return;
    Navigator.of(context).pop(openWorkbench);
    if (!openWorkbench) return;
    if (widget.onOpenWorkbench != null) {
      widget.onOpenWorkbench!();
      return;
    }
    if (widget.rule != null && tryOpenCapabilityBaseHost(context, widget.rule!)) {
      return;
    }
    if (widget.roles.any((r) => r.startsWith('audio') || r == 'lyrics-provider')) {
      Navigator.of(context).pushNamed('/audio_stage');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.rocket_launch_rounded, color: cs.primary, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '启用引导 · ${widget.title}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                  ),
                  TextButton(
                    onPressed: () => _finish(skipped: true, openWorkbench: false),
                    child: const Text('跳过引导', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              _buildStepHeader(cs),
              const SizedBox(height: 12),
              _buildStepBody(cs),
              const SizedBox(height: 14),
              _buildFooter(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStepHeader(ColorScheme cs) {
    return Row(
      children: [
        for (int i = 0; i < _stepTitles.length; i++) ...[
          if (i > 0) Expanded(child: Container(height: 1.5, color: i <= _step ? cs.primary : cs.outlineVariant)),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: i == _step ? cs.primaryContainer : cs.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              '${i + 1}. ${_stepTitles[i]}',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: i == _step ? cs.onPrimaryContainer : cs.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildStepBody(ColorScheme cs) {
    if (_step == 0) return _buildEnvStep(cs);
    if (_step == 1) return _buildImportStep(cs);
    return _buildLaunchStep(cs);
  }

  Widget _buildEnvStep(ColorScheme cs) {
    if (_probing) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 20),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2.5)),
      );
    }
    final items = _envReport?.items ?? const <RuntimeEnvItem>[];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('检查底座依赖的本地运行时就绪状态：', style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant)),
        const SizedBox(height: 8),
        if (items.isEmpty)
          const Text('当前平台仅需内置沙箱，可直接继续下一步。', style: TextStyle(fontSize: 12))
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: items.map((e) {
              final ok = e.available;
              return Chip(
                avatar: Icon(ok ? Icons.check_circle_rounded : Icons.info_outline_rounded,
                    size: 16, color: ok ? Colors.green.shade700 : cs.error),
                label: Text('${e.name} (${ok ? "已就绪" : "未配置"})', style: const TextStyle(fontSize: 11.5)),
              );
            }).toList(),
          ),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: Wrap(
            spacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _runEnvProbe,
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('重新检测', style: TextStyle(fontSize: 12)),
              ),
              OutlinedButton.icon(
                onPressed: _openEnvConfig,
                icon: const Icon(Icons.tune_rounded, size: 16),
                label: const Text('配置环境路径', style: TextStyle(fontSize: 12)),
              ),
              OutlinedButton.icon(
                onPressed: () => PlatformCapabilityMatrixSheet.show(context),
                icon: const Icon(Icons.grid_view_rounded, size: 16),
                label: const Text('跨端能力矩阵', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildImportStep(ColorScheme cs) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '平台严格保持中立白盒，不内置任何第三方源地址；请自主选择本地源清单或前往外部规则市场订阅：',
          style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant, height: 1.4),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.tonalIcon(
              onPressed: _importLocalFiles,
              icon: const Icon(Icons.file_open_rounded, size: 17),
              label: const Text('导入本地源文件', style: TextStyle(fontSize: 12)),
            ),
            OutlinedButton.icon(
              onPressed: _importLocalDir,
              icon: const Icon(Icons.folder_open_rounded, size: 17),
              label: const Text('扫描本地目录', style: TextStyle(fontSize: 12)),
            ),
            OutlinedButton.icon(
              onPressed: () {
                Navigator.of(context).pop(false);
                if (widget.onOpenMarket != null) {
                  widget.onOpenMarket!();
                } else {
                  Navigator.of(context).pushNamed('/market');
                }
              },
              icon: const Icon(Icons.storefront_rounded, size: 17),
              label: const Text('前往规则市场自选', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
        if (_importedCount > 0 || _importMessage.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: cs.primaryContainer.withOpacity(0.45), borderRadius: BorderRadius.circular(10)),
            child: Text(_importMessage.isNotEmpty ? _importMessage : '已导入 $_importedCount 项外部源',
                style: TextStyle(fontSize: 12, color: cs.onPrimaryContainer)),
          ),
        ],
      ],
    );
  }

  Widget _buildLaunchStep(ColorScheme cs) {
    final roleText = widget.roles.isEmpty ? '通用宿主能力' : widget.roles.join(' / ');
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(12)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('已就绪能力：${widget.title}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
              const SizedBox(height: 4),
              Text('声明角色：$roleText', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
              if (_importedCount > 0) ...[
                const SizedBox(height: 4),
                Text('本次新导入外部源：$_importedCount 项', style: TextStyle(fontSize: 12, color: cs.primary)),
              ],
            ],
          ),
        ),
        const SizedBox(height: 8),
        CheckboxListTile(
          value: _suppressAutoPrompt,
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text('不再自动弹出（后续可在侧边栏「能力底座」手动打开向导）', style: TextStyle(fontSize: 12)),
          onChanged: (v) => setState(() => _suppressAutoPrompt = v ?? true),
        ),
      ],
    );
  }

  Widget _buildFooter() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        if (_step > 0)
          TextButton(onPressed: () => setState(() => _step--), child: const Text('上一步'))
        else
          const SizedBox.shrink(),
        Row(
          children: [
            if (_step < 2)
              FilledButton(onPressed: () => setState(() => _step++), child: const Text('下一步'))
            else ...[
              TextButton(onPressed: () => _finish(skipped: false, openWorkbench: false), child: const Text('稍后管理')),
              const SizedBox(width: 8),
              FilledButton(onPressed: () => _finish(skipped: false, openWorkbench: true), child: const Text('立即进入工作台')),
            ],
          ],
        ),
      ],
    );
  }
}
