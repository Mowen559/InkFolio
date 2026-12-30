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
    final routeKey = SafeNavigator.deepAppRouteKey(appId, targetPage, params);
    final opened = await SafeNavigator.runWithNavLock<bool>('nav:$routeKey', () async {
      final targetPkg = await DslAppRepository.resolveAppById(appId);
      if (!mounted) return false;
      if (targetPkg == null) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('未找到目标小程序「$appId」，请先安装或启用对应规则')),
        );
        return false;
      }
      final effectivePage = targetPkg.mobilePages.containsKey(targetPage) ? targetPage : targetPkg.entryPage;
      final finalKey = SafeNavigator.deepAppRouteKey(targetPkg.id, effectivePage, params);
      _inlineBridge.pause();
      await SafeNavigator.pushUnique(
        context,
        MaterialPageRoute(
          settings: const RouteSettings(name: '/deep_app'),
          builder: (_) => DeepAppHostPage(
            pkg: targetPkg,
            initialPage: effectivePage,
            routeParams: params,
          ),
        ),
        dedupeKey: finalKey,
      );
      return true;
    });
    return opened ?? false;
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
    final nextSig = SafeNavigator.canonicalParamsSignature(params);
    final curSig = SafeNavigator.canonicalParamsSignature(widget.routeParams);
    // 1. 同页同参跳转：原地刷新而不叠加重复页面
    if (mode != 'replace' && targetPage == _pageKey && nextSig == curSig) {
      _bootPage();
      return;
    }
    // 2. 无参返回 entryPage（覆盖全部契约版本，修复影客等新版包不断叠加首页）
    if (mode == 'push' &&
        onReturn == null &&
        params.isEmpty &&
        targetPage == widget.pkg.entryPage &&
        Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
      return;
    }
    _inlineBridge.pause();
    final routeKey = SafeNavigator.deepAppRouteKey(widget.pkg.id, targetPage, params);
    final routeBuilder = MaterialPageRoute<dynamic>(
      settings: const RouteSettings(name: '/deep_app'),
      builder: (_) => DeepAppHostPage(
        pkg: widget.pkg,
        initialPage: targetPage,
        routeParams: params,
        customExecutor: _pipelineExecutor,
        sharedAppState: _appStateNotifier,
      ),
    );
    final Future<dynamic> navFuture = mode == 'replace'
        ? SafeNavigator.pushReplacementUnique(context, routeBuilder, dedupeKey: routeKey)
        : SafeNavigator.pushUnique(context, routeBuilder, dedupeKey: routeKey);
    final res = await navFuture;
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
