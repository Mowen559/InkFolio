import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/dsl/dsl_web_embed_controller.dart';
import '../../domain/dsl/deep_page_models.dart';
import 'dsl_web_embed_widget.dart';

/// 方案 A 多标签保活池：
/// - `IndexedStack` 最多保活 `keepAliveLimit`（上限 6）个活跃 `WebEmbed` 实例；
/// - 超过上限时按 LRU 顺序淘汰最早未访问的后台标签；
/// - 切出标签自动静音/暂停媒体（除非显式标记 `pinnedAudio: true`）。
class DslWebTabPoolWidget extends StatefulWidget {
  final DeepNodeDefinition node;
  final Map<String, dynamic> props;
  final DslWebEmbedRegistry? registry;
  final DslWebEventEmitter onEmitEvent;

  const DslWebTabPoolWidget({
    super.key,
    required this.node,
    required this.props,
    required this.onEmitEvent,
    this.registry,
  });

  @override
  State<DslWebTabPoolWidget> createState() => _DslWebTabPoolWidgetState();
}

class _DslWebTabPoolWidgetState extends State<DslWebTabPoolWidget> {
  final List<String> _lruOrder = [];
  final Map<String, Map<String, dynamic>> _mountedTabs = {};
  String _activeTabId = '';

  int get _keepAliveLimit {
    final raw = int.tryParse('${widget.props['keepAliveTabs'] ?? 6}') ?? 6;
    return raw.clamp(1, 6);
  }

  List<Map<String, dynamic>> _parseTabs() {
    final raw = widget.props['tabs'];
    if (raw is! List) return const [];
    final out = <Map<String, dynamic>>[];
    for (final item in raw) {
      if (item is Map) {
        final m = Map<String, dynamic>.from(item);
        final id = '${m['id'] ?? m['key'] ?? ''}'.trim();
        if (id.isNotEmpty) out.add(m);
      }
    }
    return out;
  }

  @override
  void initState() {
    super.initState();
    _reconcileTabs(notifyMute: false);
  }

  @override
  void didUpdateWidget(covariant DslWebTabPoolWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    _reconcileTabs(notifyMute: true);
  }

  void _reconcileTabs({required bool notifyMute}) {
    final incoming = _parseTabs();
    final incomingIds = <String>{};
    final incomingById = <String, Map<String, dynamic>>{};
    for (final t in incoming) {
      final id = '${t['id'] ?? t['key']}'.trim();
      incomingIds.add(id);
      incomingById[id] = t;
    }

    // 1. 移除已关闭标签
    _lruOrder.removeWhere((id) => !incomingIds.contains(id));
    _mountedTabs.removeWhere((id, _) => !incomingIds.contains(id));

    // 2. 更新现有挂载标签元数据
    for (final id in _mountedTabs.keys.toList()) {
      final next = incomingById[id];
      if (next != null) _mountedTabs[id] = next;
    }

    // 3. 确定当前激活标签
    var nextActive = '${widget.props['activeTabId'] ?? widget.props['tabId'] ?? ''}'.trim();
    if (nextActive.isEmpty || !incomingIds.contains(nextActive)) {
      nextActive = incoming.isNotEmpty ? '${incoming.first['id'] ?? incoming.first['key']}'.trim() : '';
    }

    if (nextActive.isNotEmpty && incomingById.containsKey(nextActive)) {
      _mountedTabs[nextActive] = incomingById[nextActive]!;
      _lruOrder.remove(nextActive);
      _lruOrder.add(nextActive);
    }

    // 4. 方案 A 硬上限 LRU 淘汰（最多保留 keepAliveLimit <= 6 个实例）
    while (_lruOrder.length > _keepAliveLimit) {
      final evictIdx = _lruOrder.indexWhere((id) => id != nextActive);
      if (evictIdx < 0) break;
      final victim = _lruOrder.removeAt(evictIdx);
      _mountedTabs.remove(victim);
    }

    final prevActive = _activeTabId;
    _activeTabId = nextActive;

    // 5. 自动静音非活跃标签（pinnedAudio: true 除外）并恢复当前激活标签音频
    if (notifyMute && widget.registry != null && prevActive != nextActive) {
      for (final id in _mountedTabs.keys) {
        final tab = _mountedTabs[id]!;
        final isActive = id == nextActive;
        final userMuted = tab['muted'] == true;
        final pinnedAudio = tab['pinnedAudio'] == true;
        final shouldMute = isActive ? userMuted : (!pinnedAudio || userMuted);
        unawaited(widget.registry!.dispatchCommand({
          'target': widget.node.id,
          'tabId': id,
          'command': 'setTabMuted',
          'muted': shouldMute,
        }));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ids = _lruOrder.where(_mountedTabs.containsKey).toList();
    if (ids.isEmpty) {
      return DslWebEmbedWidget(
        node: widget.node,
        props: {...widget.props, 'tabs': null},
        registry: widget.registry,
        onEmitEvent: widget.onEmitEvent,
      );
    }
    final activeIdx = ids.indexOf(_activeTabId).clamp(0, ids.length - 1);
    return IndexedStack(
      index: activeIdx,
      sizing: StackFit.expand,
      children: [
        for (final id in ids)
          Builder(
            key: ValueKey('dsl_web_pool_slot_${widget.node.id}_$id'),
            builder: (_) {
              final tab = _mountedTabs[id]!;
              final isActive = id == _activeTabId;
              final userMuted = tab['muted'] == true;
              final pinnedAudio = tab['pinnedAudio'] == true;
              final shouldMute = isActive ? userMuted : (!pinnedAudio || userMuted);
              final tabUrl = '${tab['url'] ?? (isActive ? (widget.props['url'] ?? 'about:blank') : 'about:blank')}';
              return DslWebEmbedWidget(
                key: ValueKey('dsl_web_tab_${widget.node.id}_$id'),
                node: widget.node,
                tabId: id,
                isTabActive: isActive,
                tabMuted: shouldMute,
                props: {
                  ...widget.props,
                  'tabs': null,
                  'tabId': id,
                  'url': tabUrl,
                  if (tab['ua'] != null) 'ua': tab['ua'],
                },
                registry: widget.registry,
                onEmitEvent: widget.onEmitEvent,
              );
            },
          ),
      ],
    );
  }
}
