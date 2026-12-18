import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../core/toolkits/capability_base_onboarding_service.dart';
import '../../core/toolkits/local_resource_import_service.dart';
import '../../core/toolkits/runtime_env_models.dart';
import '../../core/workbench/code_environment_config.dart';
import '../../domain/dsl/deep_app_onboarding_guide.dart';
import '../../domain/models/rule.dart';
import '../pages/workbench/code_env_config_dialog.dart';
import 'capability_base_opener.dart';

/// 按 DeepApp 清单展示能力底座向导；旧包使用不执行探测的轻量兜底。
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
  State<CapabilityBaseOnboardingDialog> createState() =>
      _CapabilityBaseOnboardingDialogState();
}

class _CapabilityBaseOnboardingDialogState
    extends State<CapabilityBaseOnboardingDialog> {
  late final DeepAppOnboardingGuide _guide = _loadGuide();
  int _step = 0;
  bool _probing = false;
  bool _hasProbed = false;
  RuntimeEnvReport? _envReport;
  int _importedCount = 0;
  String _importMessage = '';
  final Map<int, Set<int>> _checkedItems = {};

  @override
  void initState() {
    super.initState();
    _guide;
  }

  DeepAppOnboardingGuide _loadGuide() {
    try {
      final raw = widget.rule?.sourceJson;
      if (raw != null && raw.trim().isNotEmpty) {
        final package = jsonDecode(raw);
        if (package is Map && package['app'] is Map) {
          final app = Map<String, dynamic>.from(package['app'] as Map);
          final guide = DeepAppOnboardingGuide.tryParse(app['onboardingGuide']);
          if (guide != null) return guide;
        }
      }
    } catch (_) {}
    return DeepAppOnboardingGuide(
      version: 0,
      title: '${widget.title}使用指引',
      summary: '查看该能力底座的用途，然后进入页面继续操作。',
      steps: [
        DeepAppOnboardingStep(
          title: '开始使用',
          description: widget.roles.isEmpty
              ? '此底座提供「${widget.title}」相关能力，可从底座页面查看具体功能。'
              : '此底座提供 ${widget.roles.join('、')} 能力，可从底座页面查看具体功能。',
          actionId: 'open-capability',
        ),
      ],
    );
  }

  DeepAppOnboardingStep get _activeStep => _guide.steps[_step];

  Future<void> _runEnvProbe() async {
    if (mounted) setState(() => _probing = true);
    try {
      final report =
          await CapabilityBaseOnboardingService.instance.probeRuntimeSummary(
        overrideProbe: widget.probeEnvOverride,
      );
      if (mounted) {
        setState(() {
          _envReport = report;
          _hasProbed = true;
        });
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _probing = false);
    }
  }

  Future<void> _openEnvConfig() async {
    final cfg = await CodeEnvironmentConfig.load();
    final probes = await CodeEnvironmentProbe.probeAll(cfg);
    if (!mounted) return;
    final updated =
        await CodeEnvConfigDialog.show(context, current: cfg, probes: probes);
    if (updated != null && mounted) {
      await CodeEnvironmentConfig.save(updated);
      await _runEnvProbe();
    }
  }

  Future<void> _importLocalFiles() async {
    final res = await (widget.pickFilesOverride ??
        LocalResourceImportService.pickAndImportFiles)();
    if (!mounted || res == null) return;
    setState(() {
      _importedCount += res.totalCount;
      _importMessage = res.describe();
    });
  }

  Future<void> _importLocalDir() async {
    final res = await (widget.pickDirOverride ??
        LocalResourceImportService.pickAndImportDirectory)();
    if (!mounted || res == null) return;
    setState(() {
      _importedCount += res.totalCount;
      _importMessage = res.describe();
    });
  }

  Future<void> _finish(
      {required bool skipped, required bool openWorkbench}) async {
    await CapabilityBaseOnboardingService.instance.markOnboarded(
      widget.capabilityKey,
      skipped: skipped,
      guideVersion: _guide.version,
    );
    if (!mounted) return;
    Navigator.of(context).pop(openWorkbench);
    if (!openWorkbench) return;
    if (widget.onOpenWorkbench != null) {
      widget.onOpenWorkbench!();
      return;
    }
    if (widget.rule != null &&
        tryOpenCapabilityBaseHost(context, widget.rule!)) {
      return;
    }
    if (widget.roles
        .any((r) => r.startsWith('audio') || r == 'lyrics-provider')) {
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
                  Icon(Icons.rocket_launch_rounded,
                      color: cs.primary, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '启用引导 · ${_guide.title}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                  ),
                  TextButton(
                    onPressed: () =>
                        _finish(skipped: true, openWorkbench: false),
                    child: const Text('跳过引导', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              _buildStepHeader(cs),
              const SizedBox(height: 12),
              Text(_guide.summary,
                  style: TextStyle(
                      fontSize: 12, color: cs.onSurfaceVariant, height: 1.4)),
              const SizedBox(height: 10),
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
        for (int i = 0; i < _guide.steps.length; i++) ...[
          if (i > 0)
            Expanded(
                child: Container(
                    height: 1.5,
                    color: i <= _step ? cs.primary : cs.outlineVariant)),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color:
                  i == _step ? cs.primaryContainer : cs.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              '${i + 1}. ${_guide.steps[i].title}',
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(_activeStep.description,
            style: TextStyle(fontSize: 13, height: 1.45, color: cs.onSurface)),
        if (_activeStep.checklist.isNotEmpty) ...[
          const SizedBox(height: 8),
          for (var i = 0; i < _activeStep.checklist.length; i++)
            CheckboxListTile(
              value: _checkedItems[_step]?.contains(i) ?? false,
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(_activeStep.checklist[i],
                  style: const TextStyle(fontSize: 12)),
              onChanged: (checked) => setState(() {
                final current = _checkedItems.putIfAbsent(_step, () => <int>{});
                checked == true ? current.add(i) : current.remove(i);
              }),
            ),
        ],
        if (_activeStep.actionId != null) ...[
          const SizedBox(height: 10),
          _buildDeclaredAction(cs, _activeStep.actionId!),
        ],
      ],
    );
  }

  Widget _buildRuntimeProbeAction(ColorScheme cs) {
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
        if (!_hasProbed)
          FilledButton.tonalIcon(
            onPressed: _runEnvProbe,
            icon: const Icon(Icons.fact_check_rounded, size: 17),
            label: const Text('检测运行环境'),
          )
        else if (items.isEmpty)
          const Text('当前平台未报告额外运行时依赖。', style: TextStyle(fontSize: 12))
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: items.map((e) {
              final ok = e.available;
              return Chip(
                avatar: Icon(
                    ok
                        ? Icons.check_circle_rounded
                        : Icons.info_outline_rounded,
                    size: 16,
                    color: ok ? Colors.green.shade700 : cs.error),
                label: Text('${e.name} (${ok ? "已就绪" : "未配置"})',
                    style: const TextStyle(fontSize: 11.5)),
              );
            }).toList(),
          ),
        if (_hasProbed) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _runEnvProbe,
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: const Text('重新检测', style: TextStyle(fontSize: 12)),
          ),
        ],
      ],
    );
  }

  Widget _buildImportAction(ColorScheme cs) {
    if (kIsWeb) {
      return Text('当前平台暂不支持本地文件和目录导入。',
          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant));
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '仅导入你自行选择的本地资源；也可以到规则市场选择需要的内容。',
          style: TextStyle(
              fontSize: 12.5, color: cs.onSurfaceVariant, height: 1.4),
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
          ],
        ),
        if (_importedCount > 0 || _importMessage.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
                color: cs.primaryContainer.withOpacity(0.45),
                borderRadius: BorderRadius.circular(10)),
            child: Text(
                _importMessage.isNotEmpty
                    ? _importMessage
                    : '已导入 $_importedCount 项外部源',
                style: TextStyle(fontSize: 12, color: cs.onPrimaryContainer)),
          ),
        ],
      ],
    );
  }

  Widget _buildDeclaredAction(ColorScheme cs, String actionId) =>
      switch (actionId) {
        'open-capability' => FilledButton.icon(
            onPressed: () => _finish(skipped: false, openWorkbench: true),
            icon: const Icon(Icons.open_in_new_rounded, size: 17),
            label: Text('进入${widget.title}'),
          ),
        'probe-runtime' => _buildRuntimeProbeAction(cs),
        'open-runtime-settings' => OutlinedButton.icon(
            onPressed: kIsWeb ? null : _openEnvConfig,
            icon: const Icon(Icons.tune_rounded, size: 17),
            label: const Text(kIsWeb ? '当前平台不支持环境路径配置' : '配置环境路径'),
          ),
        'import-local-resources' => _buildImportAction(cs),
        'open-market' => OutlinedButton.icon(
            onPressed: _openMarket,
            icon: const Icon(Icons.storefront_rounded, size: 17),
            label: const Text('前往规则市场自选'),
          ),
        _ => const SizedBox.shrink(),
      };

  void _openMarket() {
    Navigator.of(context).pop(false);
    if (widget.onOpenMarket != null) {
      widget.onOpenMarket!();
    } else {
      Navigator.of(context).pushNamed('/market');
    }
  }

  Widget _buildFooter() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        if (_step > 0)
          TextButton(
              onPressed: () => setState(() => _step--),
              child: const Text('上一步'))
        else
          const SizedBox.shrink(),
        Row(
          children: [
            if (_step < _guide.steps.length - 1)
              FilledButton(
                  onPressed: () => setState(() => _step++),
                  child: const Text('下一步'))
            else ...[
              TextButton(
                  onPressed: () =>
                      _finish(skipped: false, openWorkbench: false),
                  child: const Text('稍后管理')),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: () => _finish(
                  skipped: false,
                  openWorkbench: _activeStep.actionId == 'open-capability',
                ),
                child: Text(_activeStep.actionId == 'open-capability'
                    ? '进入能力'
                    : '完成向导'),
              ),
            ],
          ],
        ),
      ],
    );
  }
}
