/// 音频连播异常熔断器：防止全部失效或无权限时死循环切歌
class AudioErrorBreaker {
  final int maxConsecutiveErrors;
  int _consecutiveErrors = 0;

  AudioErrorBreaker({this.maxConsecutiveErrors = 5});

  int get consecutiveErrors => _consecutiveErrors;
  bool get isTripped => _consecutiveErrors >= maxConsecutiveErrors;

  /// 记录一次底层播放异常；若连续失败次数仍低于阈值则返回 true（允许自动切下一首）
  bool recordFailureAndShouldAutoAdvance() {
    _consecutiveErrors++;
    return _consecutiveErrors < maxConsecutiveErrors;
  }

  /// 曲目成功起播并推进超过 500ms 后清零连续错误计数
  void resetIfProgressed(Duration position) {
    if (_consecutiveErrors > 0 && position.inMilliseconds > 500) {
      _consecutiveErrors = 0;
    }
  }

  void reset() {
    _consecutiveErrors = 0;
  }
}
