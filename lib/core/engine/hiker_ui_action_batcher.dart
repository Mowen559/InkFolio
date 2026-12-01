import 'dart:async';
import 'hiker_ui_actions.dart';

/// 16ms 微批合流器：将同帧内连续到达的 updateItem / deleteItem / addItem 合并为单次状态提交
class HikerUiActionBatcher {
  final Duration window;
  final void Function(List<HikerUiAction> batch) onFlush;
  final List<HikerUiAction> _queue = [];
  Timer? _timer;
  bool _disposed = false;

  static final Expando<HikerUiActionBatcher> _ownerBatchers = Expando<HikerUiActionBatcher>();

  HikerUiActionBatcher({
    required this.onFlush,
    this.window = const Duration(milliseconds: 16),
  });

  static void enqueueFor(
    Object owner,
    HikerUiAction action,
    void Function(List<HikerUiAction> batch) onFlush,
  ) {
    final existing = _ownerBatchers[owner];
    final batcher = (existing == null || existing._disposed)
        ? (_ownerBatchers[owner] = HikerUiActionBatcher(onFlush: onFlush))
        : existing;
    batcher.enqueue(action);
  }

  static void disposeFor(Object owner) {
    _ownerBatchers[owner]?.dispose();
  }

  void enqueue(HikerUiAction action) {
    if (_disposed) return;
    _queue.add(action);
    _timer ??= Timer(window, flush);
  }

  void flush() {
    _timer?.cancel();
    _timer = null;
    if (_disposed || _queue.isEmpty) return;
    final batch = List<HikerUiAction>.from(_queue);
    _queue.clear();
    onFlush(batch);
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    _queue.clear();
  }
}
