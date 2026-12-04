import 'package:flutter/material.dart';
import '../../../domain/models/rule.dart';

/// 搜索范围类型枚举
enum SearchScopeType {
  all, // 全网多源聚合
  group, // 整个分组的小程序聚合 (影视/小说/漫画/听书/工具/自定义分组)
  single, // 单个小程序规则独占搜索
  custom, // 规则内动态下发的临时子源聚合 (hiker://search + extra.rules)
}

/// 搜索范围封装实体 (支持全网、按分组聚合、按单小程序独占搜索与临时子源聚合)
class SearchScope {
  final SearchScopeType type;
  final String? groupName;
  final HikerRule? rule;
  final List<HikerRule>? customRules;
  final String? customLabel;

  const SearchScope._({
    required this.type,
    this.groupName,
    this.rule,
    this.customRules,
    this.customLabel,
  });

  factory SearchScope.all() => const SearchScope._(type: SearchScopeType.all);
  factory SearchScope.group(String group) =>
      SearchScope._(type: SearchScopeType.group, groupName: group);
  factory SearchScope.single(HikerRule rule) =>
      SearchScope._(type: SearchScopeType.single, rule: rule);
  factory SearchScope.custom(String label, List<HikerRule> rules) =>
      SearchScope._(
        type: SearchScopeType.custom,
        customLabel: label,
        customRules: rules,
      );

  String get label {
    switch (type) {
      case SearchScopeType.all:
        return '全网聚合';
      case SearchScopeType.group:
        return '${groupName ?? '默认'}组';
      case SearchScopeType.single:
        final t = rule?.title ?? '单小程序';
        return t.length > 5 ? '${t.substring(0, 4)}..' : t;
      case SearchScopeType.custom:
        final l = (customLabel ?? '').trim();
        return l.isNotEmpty ? l : '聚合搜索';
    }
  }

  String get shortLabel {
    switch (type) {
      case SearchScopeType.all:
        return '全网';
      case SearchScopeType.group:
        final g = groupName ?? '默认';
        return g.length > 3 ? '${g.substring(0, 2)}..' : g;
      case SearchScopeType.single:
        final t = rule?.title ?? '单源';
        return t.length > 3 ? '${t.substring(0, 2)}..' : t;
      case SearchScopeType.custom:
        return '聚合';
    }
  }

  IconData get icon {
    switch (type) {
      case SearchScopeType.all:
        return Icons.all_inclusive_rounded;
      case SearchScopeType.group:
        return Icons.folder_special_outlined;
      case SearchScopeType.single:
        return Icons.extension_outlined;
      case SearchScopeType.custom:
        return Icons.hub_outlined;
    }
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is SearchScope &&
        other.type == type &&
        other.groupName == groupName &&
        other.customLabel == customLabel &&
        other.rule?.id == rule?.id;
  }

  @override
  int get hashCode => Object.hash(type, groupName, customLabel, rule?.id);
}
