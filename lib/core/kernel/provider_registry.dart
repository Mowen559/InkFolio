import 'contribution_models.dart';

/// 并存能力提供方注册表（搜索源 / 弹幕 / 字幕 / 歌词 / 解析器 / 刮削）
class ProviderRegistry {
  final List<ContributedProviderDescriptor> _providers = [];
  final Set<String> _disabledKeys = {};
  final Map<String, int> _customOrder = {};

  void register(ContributedProviderDescriptor descriptor) {
    _providers.removeWhere((p) => p.uniqueKey == descriptor.uniqueKey);
    _providers.add(descriptor);
  }

  void unregisterByProvider(String providerId) {
    _providers.removeWhere((p) => p.providerId == providerId);
  }

  void removeWhere(bool Function(ContributedProviderDescriptor p) test) {
    _providers.removeWhere(test);
  }

  bool isEnabled(String uniqueKey) => !_disabledKeys.contains(uniqueKey);

  void setEnabled(String uniqueKey, bool enabled) {
    if (enabled) {
      _disabledKeys.remove(uniqueKey);
    } else {
      _disabledKeys.add(uniqueKey);
    }
  }

  void setOrder(List<String> orderedKeys) {
    _customOrder.clear();
    for (var i = 0; i < orderedKeys.length; i++) {
      _customOrder[orderedKeys[i]] = i;
    }
  }

  List<ContributedProviderDescriptor> listByRole(String role, {bool onlyEnabled = true}) {
    final list = _providers.where((p) => p.role == role && (!onlyEnabled || isEnabled(p.uniqueKey))).toList();
    list.sort((a, b) {
      final oa = _customOrder[a.uniqueKey];
      final ob = _customOrder[b.uniqueKey];
      if (oa != null && ob != null) return oa.compareTo(ob);
      if (oa != null) return -1;
      if (ob != null) return 1;
      return b.priority.compareTo(a.priority);
    });
    return list;
  }

  List<ContributedProviderDescriptor> listAll() => List.unmodifiable(_providers);

  Map<String, dynamic> exportAssembly() => {
        'disabled': _disabledKeys.toList()..sort(),
        'order': Map<String, int>.from(_customOrder),
      };

  void importAssembly(Map<String, dynamic> raw) {
    _disabledKeys.clear();
    _customOrder.clear();
    if (raw['disabled'] is List) {
      _disabledKeys.addAll((raw['disabled'] as List).map((e) => '$e'));
    }
    if (raw['order'] is Map) {
      (raw['order'] as Map).forEach((k, v) {
        final idx = int.tryParse('$v');
        if (idx != null) _customOrder['$k'] = idx;
      });
    }
  }

  void clearAllForTest() {
    _providers.clear();
    _disabledKeys.clear();
    _customOrder.clear();
  }
}
