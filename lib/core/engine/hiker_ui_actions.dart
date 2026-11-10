import '../../domain/models/rule_item.dart';

/// 海阔视界 UI Action 模型
class HikerUiAction {
  final String action; // 'addItemBefore' | 'addItemAfter' | 'updateItem' | 'deleteItem' | 'deleteItemByCls'
  final String? targetId;
  final String? cls;
  final dynamic payload; // RuleItem or List<RuleItem>

  HikerUiAction({
    required this.action,
    this.targetId,
    this.cls,
    this.payload,
  });

  factory HikerUiAction.fromJson(Map<String, dynamic> json) {
    return HikerUiAction(
      action: json['action']?.toString() ?? '',
      targetId: json['targetId']?.toString() ?? json['id']?.toString() ?? json['args']?['id']?.toString(),
      cls: json['cls']?.toString() ?? json['args']?['cls']?.toString(),
      payload: json['payload'] ?? json['args']?['item'],
    );
  }
}

/// 海阔视界动态 UI Actions 响应式状态机
/// 100% 同构对齐 PC 端 hiker-item-actions.ts
class HikerUiActions {
  /// 获取条目的唯一标识 ID (优先 extra.id，其次 url，其次 title)
  static String getItemId(RuleItem item) {
    if (item.extra != null && item.extra!['id'] != null) {
      return item.extra!['id'].toString();
    }
    if (item.url != null && item.url!.isNotEmpty && item.url != 'hiker://empty') {
      return item.url!;
    }
    return item.title;
  }

  /// 纯函数变换：将一组 UI Actions 应用到现有列表中
  static List<RuleItem> applyActions(List<RuleItem> currentItems, List<HikerUiAction> actions) {
    final List<RuleItem> next = List.from(currentItems);

    for (final act in actions) {
      final targetId = act.targetId;

      // 1. deleteItem
      if (act.action == 'deleteItem' && targetId != null) {
        next.removeWhere((it) => getItemId(it) == targetId);
        continue;
      }

      // 2. deleteItemByCls
      if (act.action == 'deleteItemByCls' && act.cls != null) {
        final targetCls = act.cls!;
        next.removeWhere((it) {
          final itemCls = it.extra?['cls']?.toString() ?? '';
          return itemCls == targetCls || itemCls.split(' ').contains(targetCls);
        });
        continue;
      }

      // 3. updateItem
      if (act.action == 'updateItem' && act.payload is Map) {
        final updatedItem = RuleItem.fromJson(Map<String, dynamic>.from(act.payload));
        final id = targetId ?? getItemId(updatedItem);
        final idx = next.indexWhere((it) => getItemId(it) == id);
        if (idx >= 0) {
          next[idx] = updatedItem;
        }
        continue;
      }

      // 4. addItemBefore / addItemAfter
      List<RuleItem> additions = [];
      if (act.payload is List) {
        for (final p in act.payload) {
          if (p is Map) additions.add(RuleItem.fromJson(Map<String, dynamic>.from(p)));
        }
      } else if (act.payload is Map) {
        additions.add(RuleItem.fromJson(Map<String, dynamic>.from(act.payload)));
      }

      if (additions.isEmpty) continue;

      // 防重复插入：若待插入项带有 ID，先剔除已存在的同 ID 项
      for (final add in additions) {
        final addId = getItemId(add);
        next.removeWhere((it) => getItemId(it) == addId);
      }

      final anchorIdx = targetId != null ? next.indexWhere((it) => getItemId(it) == targetId) : -1;
      if (anchorIdx < 0) {
        // 容错自愈：若找不到锚点，追加到列表末尾
        next.addAll(additions);
        continue;
      }

      if (act.action == 'addItemBefore') {
        next.insertAll(anchorIdx, additions);
      } else if (act.action == 'addItemAfter') {
        next.insertAll(anchorIdx + 1, additions);
      }
    }

    return next;
  }
}
