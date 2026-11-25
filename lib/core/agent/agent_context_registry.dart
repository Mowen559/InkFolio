import 'package:flutter/widgets.dart';

/// 页面级可被智能体感知的轻句柄（严禁长期持有 State/BuildContext）
class AgentPageHandle {
  final String token;
  final String route;
  final String? ruleTitle;
  final String? seriesTitle;
  final String? detailUrl;
  final int? episodeIndex;
  final int? episodeCount;
  final bool? isFavorite;
  final ScrollController? Function()? scrollControllerProvider;
  final Future<bool> Function()? onBack;
  final Future<bool> Function(String direction, double ratio)? onScroll;
  final Future<bool> Function(String ep)? onPlayEpisode;
  final Future<bool?> Function(String mode)? onToggleFavorite;
  final Future<bool> Function(String ruleName)? onSwitchRule;
  final Future<bool> Function()? onResetToHome;

  const AgentPageHandle({
    required this.token,
    required this.route,
    this.ruleTitle,
    this.seriesTitle,
    this.detailUrl,
    this.episodeIndex,
    this.episodeCount,
    this.isFavorite,
    this.scrollControllerProvider,
    this.onBack,
    this.onScroll,
    this.onPlayEpisode,
    this.onToggleFavorite,
    this.onSwitchRule,
    this.onResetToHome,
  });

  AgentPageHandle copyWith({
    String? ruleTitle,
    String? seriesTitle,
    String? detailUrl,
    int? episodeIndex,
    int? episodeCount,
    bool? isFavorite,
  }) =>
      AgentPageHandle(
        token: token,
        route: route,
        ruleTitle: ruleTitle ?? this.ruleTitle,
        seriesTitle: seriesTitle ?? this.seriesTitle,
        detailUrl: detailUrl ?? this.detailUrl,
        episodeIndex: episodeIndex ?? this.episodeIndex,
        episodeCount: episodeCount ?? this.episodeCount,
        isFavorite: isFavorite ?? this.isFavorite,
        scrollControllerProvider: scrollControllerProvider,
        onBack: onBack,
        onScroll: onScroll,
        onPlayEpisode: onPlayEpisode,
        onToggleFavorite: onToggleFavorite,
        onSwitchRule: onSwitchRule,
        onResetToHome: onResetToHome,
      );
}

/// 全局弱耦合上下文注册表（栈式管理，遵循 RULE-ISO-01）
class AgentContextRegistry extends ChangeNotifier {
  static final AgentContextRegistry instance = AgentContextRegistry._internal();
  AgentContextRegistry._internal();

  /// 允许测试创建独立实例
  AgentContextRegistry.forTesting();

  final List<AgentPageHandle> _stack = [];
  bool Function()? isMediaPlayingProvider;

  AgentPageHandle? get activeHandle => _stack.isNotEmpty ? _stack.last : null;

  AgentPageHandle? findByRoute(String route) {
    for (final handle in _stack.reversed) {
      if (handle.route == route) return handle;
    }
    return null;
  }

  /// 注册或更新页面句柄（若同 token 已存在则置顶更新）
  void register(AgentPageHandle handle) {
    _stack.removeWhere((h) => h.token == handle.token);
    _stack.add(handle);
    notifyListeners();
  }

  /// 仅更新已注册 token 的元数据，不改变栈顺序
  void updateMetadata(
    String token, {
    String? ruleTitle,
    String? seriesTitle,
    String? detailUrl,
    int? episodeIndex,
    int? episodeCount,
    bool? isFavorite,
  }) {
    final idx = _stack.indexWhere((h) => h.token == token);
    if (idx == -1) return;
    _stack[idx] = _stack[idx].copyWith(
      ruleTitle: ruleTitle,
      seriesTitle: seriesTitle,
      detailUrl: detailUrl,
      episodeIndex: episodeIndex,
      episodeCount: episodeCount,
      isFavorite: isFavorite,
    );
    notifyListeners();
  }

  /// 页面销毁时按 token 精准注销
  void unregister(String token) {
    final before = _stack.length;
    _stack.removeWhere((h) => h.token == token);
    if (_stack.length != before) notifyListeners();
  }

  void clear() {
    _stack.clear();
    notifyListeners();
  }

  /// 生成脱敏只读上下文快照
  Map<String, dynamic> toContextSnapshot({bool isPlaying = false}) {
    final active = activeHandle;
    final hasScroll = active?.onScroll != null || active?.scrollControllerProvider?.call()?.hasClients == true;
    return {
      'route': active?.route ?? '/',
      'ruleTitle': active?.ruleTitle,
      'seriesTitle': active?.seriesTitle,
      'detailUrl': active?.detailUrl,
      'episodeIndex': active?.episodeIndex,
      'episodeCount': active?.episodeCount,
      'isFavorite': active?.isFavorite,
      'isPlaying': isPlaying || (isMediaPlayingProvider?.call() ?? false),
      'canGoBack': _stack.length > 1 || active?.onBack != null,
      'canScroll': hasScroll,
    };
  }
}
