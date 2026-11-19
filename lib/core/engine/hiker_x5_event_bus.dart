import 'dart:async';

/// 内嵌 X5 WebView 实时控制事件类型
enum HikerX5EventKind {
  refreshUrl,
  refreshDesc,
}

/// 内嵌 X5 WebView 事件载荷 (对应海阔原生 refreshX5WebView / refreshX5Desc)
class HikerX5Event {
  final HikerX5EventKind kind;
  final String payload;
  final String? ruleTitle;

  const HikerX5Event({
    required this.kind,
    required this.payload,
    this.ruleTitle,
  });
}

/// 全局轻量事件总线：连接 JS 沙箱与活跃的 HikerEmbeddedWebView 实例
class HikerX5EventBus {
  HikerX5EventBus._();
  static final HikerX5EventBus instance = HikerX5EventBus._();

  final StreamController<HikerX5Event> _controller =
      StreamController<HikerX5Event>.broadcast();

  Stream<HikerX5Event> get stream => _controller.stream;

  void emitRefreshUrl(String url, {String? ruleTitle}) {
    if (!_controller.isClosed) {
      _controller.add(HikerX5Event(
        kind: HikerX5EventKind.refreshUrl,
        payload: url,
        ruleTitle: ruleTitle,
      ));
    }
  }

  void emitRefreshDesc(String desc, {String? ruleTitle}) {
    if (!_controller.isClosed) {
      _controller.add(HikerX5Event(
        kind: HikerX5EventKind.refreshDesc,
        payload: desc,
        ruleTitle: ruleTitle,
      ));
    }
  }
}
