part of 'deep_app_host_page.dart';

extension _DeepAppHostNavigation on _DeepAppHostPageState {
  void _disposeAgentHandle() {
    if (_agentToken != null) AgentContextRegistry.instance.unregister(_agentToken!);
    _agentToken = null;
  }

  void _syncAgentHandle() {
    final next = 'deep_app_${widget.pkg.id}_$_pageKey';
    if (_agentToken != null && _agentToken != next) AgentContextRegistry.instance.unregister(_agentToken!);
    _agentToken = next;
    AgentContextRegistry.instance.register(AgentPageHandle(
      token: next, route: '/deep_app', ruleTitle: widget.pkg.name,
      onBack: () async { if (!mounted || !Navigator.of(context).canPop()) return false; _handleNavigateBack(1, null); return true; },
    ));
  }

  Future<bool> _navigateApp(String appId, String targetPage, Map<String, dynamic> params) async {
    final targetPkg = await DslAppRepository.resolveAppById(appId);
    if (!mounted) return false;
    if (targetPkg == null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('未找到目标小程序「$appId」，请先安装或启用对应规则')),
      );
      return false;
    }
    _inlineBridge.pause();
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DeepAppHostPage(
          pkg: targetPkg,
          initialPage: targetPage,
          routeParams: params,
        ),
      ),
    );
    return true;
  }

  void _handleNavigateBack(int delta, Map<String, dynamic>? result) {
    if (!mounted) return;
    _inlineBridge.pause();
    final nav = Navigator.of(context);
    for (var i = 0; i < delta && nav.canPop(); i++) {
      nav.pop(i == 0 ? result : null);
    }
  }

  Future<void> _navigateEx(
    String targetPage,
    Map<String, dynamic> params,
    String mode,
    List<Map<String, dynamic>>? onReturn,
  ) async {
    if (!widget.pkg.mobilePages.containsKey(targetPage) || !mounted) return;
    if (!widget.pkg.isV2Contract &&
        mode == 'push' &&
        onReturn == null &&
        params.isEmpty &&
        targetPage == widget.pkg.entryPage &&
        Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
      return;
    }
    _inlineBridge.pause();
    final nav = Navigator.of(context);
    final routeBuilder = MaterialPageRoute<dynamic>(
      builder: (_) => DeepAppHostPage(
        pkg: widget.pkg,
        initialPage: targetPage,
        routeParams: params,
        customExecutor: _pipelineExecutor,
        sharedAppState: _appStateNotifier,
      ),
    );
    final res = mode == 'replace' ? await nav.pushReplacement(routeBuilder) : await nav.push(routeBuilder);
    if (!mounted) return;
    final eventPayload = {'result': res is Map ? Map<String, dynamic>.from(res) : res};
    if (onReturn != null && onReturn.isNotEmpty) await _runActions(onReturn, event: eventPayload);
    final pageDef = widget.pkg.mobilePages[_pageKey];
    if (pageDef != null && pageDef.onResume.isNotEmpty) {
      await _runActions(pageDef.onResume, event: eventPayload);
      return;
    }
    if (widget.pkg.isV2Contract || (onReturn != null && onReturn.isNotEmpty)) return;
    final patch = <String, dynamic>{};
    for (final e
        in const {'loadFavorites': 'favorites', 'loadHistory': 'history', 'loadTracking': 'tracking'}.entries) {
      if (!_state.containsKey(e.value) || !widget.pkg.pipelines.containsKey(e.key)) continue;
      try {
        final out = await _pipelineExecutor.execute(widget.pkg, e.key,
            {'state': _state, 'appState': _appStateNotifier.value, 'route': widget.routeParams, 'form': _form},
            bypassCache: true);
        patch[e.value] = out.data;
      } catch (_) {}
    }
    if (mounted && patch.isNotEmpty) _mutateHost(() => _state = {..._state, ...patch});
  }
}
