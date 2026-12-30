import 'package:flutter/material.dart';

/// 开发者手册一级标签分类（DeepPage DSL 已统一为单一标准版本，不再区分 v1/v2/v3）
enum ManualTabId {
  overview,
  hiker,
  dsl,
  capabilities,
}

extension ManualTabIdMeta on ManualTabId {
  String get label => switch (this) {
        ManualTabId.overview => '总览指南',
        ManualTabId.hiker => '海阔规则',
        ManualTabId.dsl => 'DeepPage DSL',
        ManualTabId.capabilities => '能力字典',
      };

  IconData get icon => switch (this) {
        ManualTabId.overview => Icons.menu_book_outlined,
        ManualTabId.hiker => Icons.code_rounded,
        ManualTabId.dsl => Icons.auto_awesome_outlined,
        ManualTabId.capabilities => Icons.extension_outlined,
      };
}

/// 手册参数表格行
class ManualTableRow {
  final String name;
  final String detail;
  final String? example;

  const ManualTableRow({
    required this.name,
    required this.detail,
    this.example,
  });
}

/// 手册可复制代码块
class ManualCodeBlock {
  final String label;
  final String language;
  final String code;

  const ManualCodeBlock({
    required this.label,
    required this.language,
    required this.code,
  });
}

/// 开发者手册单个结构化章节
class ManualSection {
  final String id;
  final String title;
  final String? badge;
  final String summary;
  final List<String> bullets;
  final List<ManualTableRow> rows;
  final List<ManualCodeBlock> codeBlocks;
  final String? callout;
  final bool isWarningCallout;

  const ManualSection({
    required this.id,
    required this.title,
    this.badge,
    required this.summary,
    this.bullets = const [],
    this.rows = const [],
    this.codeBlocks = const [],
    this.callout,
    this.isWarningCallout = false,
  });

  /// 大小写不敏感关键词匹配，用于全局搜索过滤
  bool matchesQuery(String rawQuery) {
    final q = rawQuery.trim().toLowerCase();
    if (q.isEmpty) return true;
    if (title.toLowerCase().contains(q) || summary.toLowerCase().contains(q)) {
      return true;
    }
    if ((badge ?? '').toLowerCase().contains(q) ||
        (callout ?? '').toLowerCase().contains(q)) {
      return true;
    }
    for (final b in bullets) {
      if (b.toLowerCase().contains(q)) return true;
    }
    for (final r in rows) {
      if (r.name.toLowerCase().contains(q) ||
          r.detail.toLowerCase().contains(q) ||
          (r.example ?? '').toLowerCase().contains(q)) {
        return true;
      }
    }
    for (final c in codeBlocks) {
      if (c.label.toLowerCase().contains(q) || c.code.toLowerCase().contains(q)) {
        return true;
      }
    }
    return false;
  }
}
