import 'dart:async';

import 'package:flutter/material.dart';
import '../../core/bootstrap/data_bootstrap_coordinator.dart';
import '../../core/bootstrap/data_bootstrap_manifest_client.dart';
import '../../core/bootstrap/data_bootstrap_models.dart';
import '../../core/bootstrap/subscription_component_dependency.dart';
import '../../core/toolkits/runtime_env_detector_service.dart';
import '../pages/sync/rule_sources_subpage.dart';
import 'data_bootstrap_capability_step.dart';
import 'data_bootstrap_dependency_banner.dart';
import 'data_bootstrap_runtime_probe_panel.dart';
import 'data_bootstrap_wizard_chrome.dart';
import 'data_bootstrap_wizard_step_view.dart';

/// 分板块单步初始化与能力底座引导向导（按步骤分片加载执行、默认推荐勾选、支持断点继续与卸载回滚）
class DataBootstrapWizardPage extends StatefulWidget {
  final Future<BootstrapCatalogBundle> Function()? catalogLoaderOverride;
  final DataBootstrapCoordinator? coordinatorOverride;
  final BootstrapDomain? initialDomain;
  final bool isOnboardingFlow;
  final CapabilityListLoader? capabilityLoaderOverride;
  final CapabilityInstalledLoader? capabilityInstalledLoaderOverride;
  final CapabilityInstaller? capabilityInstallerOverride;
  final CapabilityUninstaller? capabilityUninstallerOverride;
  final Future<RuntimeEnvReport> Function()? runtimeProbeOverride;
  final Future<bool> Function(String appId)? dependencyCheckerOverride;

  const DataBootstrapWizardPage({
    super.key,
    this.catalogLoaderOverride,
    this.coordinatorOverride,
    this.initialDomain,
    this.isOnboardingFlow = false,
    this.capabilityLoaderOverride,
    this.capabilityInstalledLoaderOverride,
    this.capabilityInstallerOverride,
    this.capabilityUninstallerOverride,
    this.runtimeProbeOverride,
    this.dependencyCheckerOverride,
  });

  @override
  State<DataBootstrapWizardPage> createState() => _DataBootstrapWizardPageState();
}

class _DataBootstrapWizardPageState extends State<DataBootstrapWizardPage> {
  late final DataBootstrapCoordinator _coord =
      widget.coordinatorOverride ?? DataBootstrapCoordinator.instance;
  late final CapabilityStepController _capCtrl = CapabilityStepController(
    loaderOverride: widget.capabilityLoaderOverride,
    installedLoaderOverride: widget.capabilityInstalledLoaderOverride,
    installerOverride: widget.capabilityInstallerOverride,
    uninstallerOverride: widget.capabilityUninstallerOverride,
  );

  BootstrapCatalogBundle? _bundle;
  bool _loading = true;
  String? _loadError;
  final Set<String> _selectedIds = <String>{};
  Set<String> _alreadySatisfiedIds = <String>{};
  Set<BootstrapDomain> _missingDepDomains = <BootstrapDomain>{};
  bool _selectionInitialized = false;
  RuntimeEnvReport? _envReport;
  bool _probingEnv = false;
  String? _envProbeError;
  int _stepIndex = 0;

  @override
  void initState() {
    super.initState();
    _coord.addListener(_onCoordChanged);
    unawaited(_boot());
  }

  @override
  void dispose() {
    _coord.removeListener(_onCoordChanged);
    super.dispose();
  }

  void _onCoordChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _boot() async {
    await _coord.ensureLoaded();
    await _loadCatalog();
  }

  Future<RuntimeEnvReport?> _probeRuntimeEnv({bool updateState = true}) async {
    if (widget.catalogLoaderOverride != null && widget.runtimeProbeOverride == null) {
      return null;
    }
    if (updateState && mounted) {
      setState(() {
        _probingEnv = true;
        _envProbeError = null;
      });
    }
    try {
      final report = await (widget.runtimeProbeOverride != null
          ? widget.runtimeProbeOverride!()
          : RuntimeEnvDetectorService.probeAll());
      if (!mounted) return report;
      final bundle = _bundle;
      final satisfied = <String>{};
      if (bundle != null) {
        for (final it in bundle.itemsByDomain[BootstrapDomain.runtimeEnv] ?? const <BootstrapCatalogItem>[]) {
          if (BootstrapRuntimeSmartSelector.isAlreadySatisfied(it, report)) {
            satisfied.add(it.id);
          }
        }
      }
      if (updateState) {
        setState(() {
          _envReport = report;
          _probingEnv = false;
          _alreadySatisfiedIds = satisfied;
        });
      }
      return report;
    } catch (e) {
      if (updateState && mounted) {
        setState(() {
          _probingEnv = false;
          _envProbeError = '$e'.replaceFirst('Bad state: ', '');
        });
      }
      return null;
    }
  }

  Future<void> _loadCatalog({bool forceRefresh = false}) async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    final probeFuture = _probeRuntimeEnv(updateState: false);
    try {
      final catalogFuture = widget.catalogLoaderOverride != null
          ? widget.catalogLoaderOverride!()
          : DataBootstrapManifestClient.fetchCatalog(forceRefresh: forceRefresh);
      final capFuture = _capCtrl.load(
        hasCustomCatalogOverride: widget.catalogLoaderOverride != null,
        forceRefresh: forceRefresh,
      );
      final bundle = await catalogFuture;
      await capFuture;
      final report = await probeFuture;
      final missingDeps = await _checkMissingDeps(bundle);
      if (!mounted) return;

      final satisfied = <String>{};
      final defaultPick = <String>{};
      for (final item in bundle.allItems) {
        final cp = _coord.checkpointFor(item.id);
        if (cp?.status == BootstrapTaskStatus.completed) continue;
        if (BootstrapRuntimeSmartSelector.isAlreadySatisfied(item, report)) {
          satisfied.add(item.id);
          continue;
        }
        if (item.recommended) defaultPick.add(item.id);
      }

      final previewSteps = _buildSteps(bundle);
      var initialStep = _stepIndex;
      if (widget.initialDomain != null) {
        final idx = previewSteps.indexWhere((s) => s.domain == widget.initialDomain);
        if (idx >= 0) initialStep = idx;
      }

      setState(() {
        _bundle = bundle;
        _envReport = report ?? _envReport;
        _alreadySatisfiedIds = satisfied;
        _missingDepDomains = missingDeps;
        if (!_selectionInitialized) {
          _selectedIds
            ..clear()
            ..addAll(defaultPick);
          _selectionInitialized = true;
        }
        final maxStep = previewSteps.length - 1;
        _stepIndex = initialStep.clamp(0, maxStep < 0 ? 0 : maxStep);
        _loading = false;
      });
    } catch (e) {
      final report = await probeFuture;
      if (!mounted) return;
      setState(() {
        _envReport = report ?? _envReport;
        _loadError = '$e'.replaceFirst('Bad state: ', '');
        _loading = false;
      });
    }
  }

  Future<Set<BootstrapDomain>> _checkMissingDeps(BootstrapCatalogBundle bundle) async {
    final missing = <BootstrapDomain>{};
    if (widget.catalogLoaderOverride != null && widget.dependencyCheckerOverride == null) return missing;
    for (final sec in bundle.sections) {
      final dep = SubscriptionComponentDependency.forDomain(sec.domain);
      if (dep == null) continue;
      final ok = await SubscriptionComponentDependency.isInstalled(dep.appId, checkerOverride: widget.dependencyCheckerOverride);
      if (!ok) missing.add(sec.domain);
    }
    return missing;
  }

  List<WizardStepDescriptor> _buildSteps(BootstrapCatalogBundle bundle) {
    final capStep = WizardStepDescriptor(
      keyId: 'capability_bases',
      title: '规则仓库能力底座',
      shortTitle: '能力底座',
      subtitle: '先安装解析底座组件，后续 TVBox / CatVod / Python 订阅才能正常导入',
      isCompleted: _capCtrl.allInstalled,
    );
    final list = <WizardStepDescriptor>[];
    final capFirst = _capCtrl.items.isNotEmpty ||
        _capCtrl.loadError != null ||
        widget.capabilityLoaderOverride != null ||
        widget.catalogLoaderOverride == null;
    var capInserted = false;
    for (final sec in bundle.sections) {
      if (capFirst && !capInserted && sec.domain != BootstrapDomain.runtimeEnv) {
        list.add(capStep);
        capInserted = true;
      }
      final items = bundle.itemsByDomain[sec.domain] ?? const [];
      final done = items.isNotEmpty && items.every((it) => _coord.checkpointFor(it.id)?.status == BootstrapTaskStatus.completed);
      list.add(WizardStepDescriptor(
        keyId: sec.domain.wireName, title: sec.title,
        shortTitle: _shortTitleFor(sec.domain, sec.title), subtitle: sec.subtitle,
        domain: sec.domain, sectionMeta: sec, isCompleted: done,
      ));
    }
    if (!capInserted) list.add(capStep);
    return list;
  }

  String _shortTitleFor(BootstrapDomain d, String fallback) => switch (d) {
        BootstrapDomain.runtimeEnv => '运行环境',
        BootstrapDomain.tvbox => 'TVBox',
        BootstrapDomain.catvod => 'CatVod',
        BootstrapDomain.python => 'Python',
        BootstrapDomain.hiker => '海阔口令',
      };

  int _pickedCountForStep(WizardStepDescriptor step, BootstrapCatalogBundle bundle) {
    if (step.isCapabilityStep) return _capCtrl.pickedPendingCount;
    final items = bundle.itemsByDomain[step.domain] ?? const [];
    return items
        .where((it) =>
            _selectedIds.contains(it.id) &&
            _coord.checkpointFor(it.id)?.status != BootstrapTaskStatus.completed)
        .length;
  }

  Future<void> _executeCurrentStep(List<WizardStepDescriptor> steps) async {
    final bundle = _bundle;
    if (bundle == null || steps.isEmpty) return;
    final step = steps[_stepIndex];
    final isLast = _stepIndex >= steps.length - 1;

    if (step.isCapabilityStep) {
      final ok = await _capCtrl.installSelected(() { if (mounted) setState(() {}); });
      final missingDeps = await _checkMissingDeps(bundle);
      if (!mounted) return;
      setState(() => _missingDepDomains = missingDeps);
      if (ok) { _advanceOrFinish(isLast); } else {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('部分能力底座导入失败，可重试或跳过本步')));
      }
      return;
    }

    final domainItems = bundle.itemsByDomain[step.domain] ?? const [];
    final pendingSelected = domainItems.where((it) => _selectedIds.contains(it.id) && _coord.checkpointFor(it.id)?.status != BootstrapTaskStatus.completed).toList();
    if (pendingSelected.isEmpty) { _advanceOrFinish(isLast); return; }

    final missingDep = step.domain != null && _missingDepDomains.contains(step.domain) ? SubscriptionComponentDependency.forDomain(step.domain!) : null;
    if (missingDep != null) {
      final capIdx = steps.indexWhere((s) => s.isCapabilityStep);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('请先安装依赖组件「${missingDep.displayName}」(${missingDep.appId})')));
      if (capIdx >= 0) setState(() => _stepIndex = capIdx);
      return;
    }

    final allOk = await _coord.runStepItems(pendingSelected, repoUrl: bundle.repoUrl);
    if (!mounted) return;
    if (step.domain == BootstrapDomain.runtimeEnv) {
      unawaited(_probeRuntimeEnv());
    }
    if (allOk) {
      _advanceOrFinish(isLast);
    } else {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('本步存在失败条目，可查看原因后重试或跳过本步')),
      );
    }
  }

  void _resumeWithDepCheck(List<WizardStepDescriptor> steps) {
    final missing = _coord.state.checkpoints.values.where((cp) => (cp.status == BootstrapTaskStatus.paused || cp.status == BootstrapTaskStatus.failed) && _missingDepDomains.contains(cp.item.domain)).map((cp) => cp.item.domain).toSet();
    if (missing.isEmpty) { unawaited(_coord.resumePending()); return; }
    final dep = SubscriptionComponentDependency.forDomain(missing.first);
    final capIdx = steps.indexWhere((s) => s.isCapabilityStep);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('断点任务缺少依赖组件「${dep?.displayName ?? ''}」(${dep?.appId ?? ''})，请先安装')));
    if (capIdx >= 0) setState(() => _stepIndex = capIdx);
  }

  Future<void> _refreshMissingDeps() async {
    final bundle = _bundle;
    if (bundle == null) return;
    final missingDeps = await _checkMissingDeps(bundle);
    if (mounted) setState(() => _missingDepDomains = missingDeps);
  }

  void _advanceOrFinish(bool isLast) {
    if (isLast) {
      Navigator.of(context).maybePop(true);
    } else {
      setState(() => _stepIndex++);
    }
  }

  Future<void> _confirmUninstallAll() async {
    final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('卸载全部初始化数据'),
            content: const Text('将精准移除所有通过初始化向导导入的订阅包、海阔规则、Python 文件及沙箱运行环境，此操作不可撤销。'),
            actions: [
              TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
              FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('确认卸载')),
            ],
          ),
        ) ??
        false;
    if (ok) await _coord.uninstallAll();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final state = _coord.state;
    final steps = _bundle == null ? const <WizardStepDescriptor>[] : _buildSteps(_bundle!);
    final isBusy = _coord.isRunning || _capCtrl.isInstalling;

    return Scaffold(
      appBar: AppBar(
        title: const Text('初始化向导'),
        actions: [
          if (widget.isOnboardingFlow)
            TextButton(
              key: const ValueKey('bootstrap_skip_btn'),
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('跳过全部'),
            ),
          IconButton(
            tooltip: '刷新清单',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _loading || isBusy ? null : () => _loadCatalog(forceRefresh: true),
          ),
          if (_coord.hasCompletedArtifacts)
            PopupMenuButton<String>(
              onSelected: (v) {
                if (v == 'uninstall_all') unawaited(_confirmUninstallAll());
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'uninstall_all', child: Text('一键卸载全部初始化数据')),
              ],
            ),
        ],
      ),
      body: Column(
        children: [
          WizardStatusBanner(
            isRunning: _coord.isRunning,
            hasResumableSession: _coord.hasResumableSession,
            state: state,
            onPause: _coord.pauseAll,
            onResume: () => _resumeWithDepCheck(steps),
          ),
          if (_loading)
            const Expanded(child: Center(child: CircularProgressIndicator()))
          else if (_loadError != null)
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                children: [
                  if (_envReport != null || _probingEnv || _envProbeError != null || widget.catalogLoaderOverride == null)
                    BootstrapRuntimeProbeCard(
                      report: _envReport,
                      isProbing: _probingEnv,
                      probeError: _envProbeError,
                      onReprobe: () => unawaited(_probeRuntimeEnv()),
                    ),
                  WizardCatalogErrorView(
                    errorText: _loadError ?? '清单加载失败',
                    onRetry: _loadCatalog,
                    onAddSource: () => Navigator.of(context)
                        .push(MaterialPageRoute(builder: (_) => const RuleSourcesSubpage()))
                        .then((_) => _loadCatalog()),
                  ),
                ],
              ),
            )
          else
            Expanded(child: _buildStepBody(theme, cs, steps, isBusy)),
        ],
      ),
      bottomNavigationBar: _loading || _bundle == null || steps.isEmpty
          ? null
          : WizardBottomActionBar(
              pickedCount: _pickedCountForStep(steps[_stepIndex], _bundle!),
              canGoPrev: _stepIndex > 0,
              isLastStep: _stepIndex >= steps.length - 1,
              isBusy: isBusy,
              isOnboardingFlow: widget.isOnboardingFlow,
              onPrev: () => setState(() => _stepIndex--),
              onSkipStep: () => _advanceOrFinish(_stepIndex >= steps.length - 1),
              onPrimaryAction: () => _executeCurrentStep(steps),
              onContinueInBackground: () => Navigator.of(context).maybePop(true),
            ),
    );
  }

  Widget _buildStepBody(
    ThemeData theme,
    ColorScheme cs,
    List<WizardStepDescriptor> steps,
    bool isBusy,
  ) {
    final bundle = _bundle!;
    final active = steps[_stepIndex];

    return Column(
      children: [
        WizardStepHeader(
          steps: steps,
          currentIndex: _stepIndex,
          onSelectStep: isBusy ? (_) {} : (i) => setState(() => _stepIndex = i),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
            children: [
              if (active.isCapabilityStep)
                BootstrapCapabilityStepCard(
                  controller: _capCtrl,
                  onRefresh: () => unawaited(_loadCatalog(forceRefresh: true)),
                  onStateChanged: () { if (mounted) { setState(() {}); unawaited(_refreshMissingDeps()); } },
                )
              else ...[
                if (active.domain == BootstrapDomain.runtimeEnv &&
                    (_envReport != null || _probingEnv || _envProbeError != null || widget.catalogLoaderOverride == null))
                  BootstrapRuntimeProbeCard(
                    report: _envReport,
                    isProbing: _probingEnv,
                    probeError: _envProbeError,
                    onReprobe: () => unawaited(_probeRuntimeEnv()),
                  ),
                BootstrapDomainStepCard(
                  section: active.sectionMeta!,
                  items: bundle.itemsByDomain[active.domain] ?? const [],
                  selectedIds: _selectedIds,
                  alreadySatisfiedIds: _alreadySatisfiedIds,
                  headerBanner: (active.domain != null && _missingDepDomains.contains(active.domain))
                      ? BootstrapMissingDependencyBanner(
                          dependency: SubscriptionComponentDependency.forDomain(active.domain!)!,
                          isBusy: isBusy,
                          onGoToCapabilityStep: () {
                            final capIdx = steps.indexWhere((s) => s.isCapabilityStep);
                            if (capIdx >= 0) setState(() => _stepIndex = capIdx);
                          },
                        )
                      : null,
                  checkpointFor: _coord.checkpointFor,
                  isRunning: isBusy,
                  onToggleItem: (id, selected) => setState(() => selected ? _selectedIds.add(id) : _selectedIds.remove(id)),
                  onToggleAll: (selectAll, selectable) => setState(() {
                    for (final it in selectable) { selectAll ? _selectedIds.add(it.id) : _selectedIds.remove(it.id); }
                  }),
                  onUninstallItem: (id) async { await _coord.uninstallItem(id); if (active.domain == BootstrapDomain.runtimeEnv) await _probeRuntimeEnv(); },
                  onUninstallDomain: () async { await _coord.uninstallDomain(active.domain!); if (active.domain == BootstrapDomain.runtimeEnv) await _probeRuntimeEnv(); },
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
