import '../../history/history_display_formatter.dart';
import '../danmaku_plugin_provider.dart';

/// 播放器单集弹幕会话调度守卫与视频就绪态门控
///
/// 职责边界：
/// 1. 按剧集语义身份（detailUrl + episodeIndex + seriesTitle + episodeTitle）单飞去重，
///    防止切换线路、自动故障转移（Failover）、lazyRule 凭据自愈或同集重播反复拉取新弹幕；
/// 2. 判定视频是否已彻底加载完毕（已初始化 + 已出首帧 + 非解析中 + 非断点待恢复 + 无报错 + 时长就绪），
///    未就绪前禁止渲染或滚动弹幕。
class DanmakuSessionCoordinator {
  String? _activeEpisodeKey;
  String? _inFlightKey;
  String? _completedKey;
  int _requestToken = 0;

  String? get activeEpisodeKey => _activeEpisodeKey;
  String? get completedKey => _completedKey;
  String? get inFlightKey => _inFlightKey;

  /// 构建单集语义键（与具体播放线路/CDN URL 解耦）
  static String buildEpisodeKey({
    String? detailUrl,
    required String seriesTitle,
    required int episodeIndex,
    required String episodeTitle,
  }) {
    final normDetail = (detailUrl ?? '').trim();
    final normSeries = seriesTitle.trim();
    final normEp = episodeTitle.trim();
    return '$normDetail::$episodeIndex::$normSeries::$normEp';
  }

  /// 基于原始剧名与分集文案标准化生成单集语义键
  static String buildDisplayEpisodeKey({
    String? detailUrl,
    required String rawTitle,
    String? explicitSeriesTitle,
    String? episodeTitle,
    String? initialEpisodeTitle,
    String? ruleTitle,
    required int episodeIndex,
    required int episodeCount,
  }) {
    final parsed = HistoryDisplayFormatter.extractSeriesAndEpisode(
      rawTitle: rawTitle,
      explicitSeriesTitle: explicitSeriesTitle,
      episodeTitle: episodeTitle,
      initialEpisodeTitle: initialEpisodeTitle,
      ruleTitle: ruleTitle,
      episodeIndex: episodeIndex,
      episodeCount: episodeCount,
    );
    return buildEpisodeKey(
      detailUrl: detailUrl,
      seriesTitle: parsed.seriesTitle,
      episodeIndex: episodeIndex,
      episodeTitle: parsed.episodeTitle,
    );
  }

  /// 仅当视频已彻底完成加载并就绪出画时允许弹幕渲染与滚动
  static bool isVideoReadyForDanmaku({
    required bool danmakuEnabled,
    required bool hasDanmakuItems,
    required bool isInitialized,
    required bool hasRenderedFirstFrame,
    required bool isResolvingSource,
    required bool isResumePending,
    required String? playbackError,
    required Duration duration,
  }) {
    if (!danmakuEnabled || !hasDanmakuItems) return false;
    if (!isInitialized || !hasRenderedFirstFrame) return false;
    if (isResolvingSource || isResumePending) return false;
    if (playbackError != null || duration <= Duration.zero) return false;
    return true;
  }

  /// 尝试开启本集弹幕自动匹配；若本集已完成匹配或正在匹配（如换线、重试、Failover），返回 `null` 直接复用
  int? beginAutoLoad(String episodeKey) {
    if (_inFlightKey == episodeKey || _completedKey == episodeKey) {
      return null;
    }
    _activeEpisodeKey = episodeKey;
    _inFlightKey = episodeKey;
    _requestToken++;
    return _requestToken;
  }

  /// 校验异步弹幕结果是否仍归属当前有效单集请求；有效则落账完成态防止同集换线重复请求
  bool completeAutoLoad(int token, String episodeKey) {
    if (token != _requestToken || _activeEpisodeKey != episodeKey || _inFlightKey != episodeKey) {
      return false;
    }
    _inFlightKey = null;
    _completedKey = episodeKey;
    return true;
  }

  /// 异常中断时释放正在进行中的单飞占位，但保留已完成状态不受影响
  void failAutoLoad(int token, String episodeKey) {
    if (token == _requestToken && _inFlightKey == episodeKey) {
      _inFlightKey = null;
    }
  }

  /// 单集弹幕静默自动装载（同一集换线/重试绝不重复请求；切新集后自动失效丢弃旧响应）
  Future<DanmakuMatchResult?> loadEpisodeDanmakuIfNeeded({
    required String episodeKey,
    required String Function() readCurrentEpisodeKey,
    required Future<DanmakuMatchResult?> Function() loader,
  }) async {
    final token = beginAutoLoad(episodeKey);
    if (token == null) return null;
    try {
      final result = await loader();
      if (readCurrentEpisodeKey() != episodeKey || !completeAutoLoad(token, episodeKey)) {
        return null;
      }
      return result;
    } catch (_) {
      failAutoLoad(token, episodeKey);
      rethrow;
    }
  }

  /// 手动匹配或导入本地 XML 后锁定本集完成态
  void markManualLoaded(String episodeKey) {
    _activeEpisodeKey = episodeKey;
    _inFlightKey = null;
    _completedKey = episodeKey;
    _requestToken++;
  }

  /// 恢复画中画/全屏会话时同步既有弹幕状态
  void syncRestoredEpisode(String episodeKey, {required bool hasDanmakuItems}) {
    _activeEpisodeKey = episodeKey;
    _inFlightKey = null;
    _completedKey = hasDanmakuItems ? episodeKey : null;
    _requestToken++;
  }

  /// 切换到真正的新分集时重置会话状态；若为同一集仅切换线路则保持已有状态
  bool isSameEpisodeKey(String episodeKey) => _activeEpisodeKey == episodeKey;

  void resetForNewEpisode([String? nextEpisodeKey]) {
    _activeEpisodeKey = nextEpisodeKey;
    _inFlightKey = null;
    _completedKey = null;
    _requestToken++;
  }
}
