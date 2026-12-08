import 'package:flutter/foundation.dart';
import '../../domain/models/rule.dart';
import 'hiker_rule_draft_runner.dart';
import 'authoring/authoring_preview.dart';

/// 内存态海阔规则草稿热更新快照
class HikerDraftHotReloadSnapshot {
  final int revision;
  final String? authoringRunId;
  final HikerRule rule;
  final HikerDraftEntry entry;
  final String? pagePath;
  final String? targetUrl;
  final String keyword;
  final int page;
  final DateTime updatedAt;

  const HikerDraftHotReloadSnapshot({
    required this.revision,
    this.authoringRunId,
    required this.rule,
    required this.entry,
    this.pagePath,
    this.targetUrl,
    this.keyword = '',
    this.page = 1,
    required this.updatedAt,
  });
}

/// 面向海阔规则草稿的跨页无状态热更新事件总线（绝不写入 hk_rules 正式数据库）
class HikerDraftHotReloadBus extends ChangeNotifier {
  static final HikerDraftHotReloadBus instance = HikerDraftHotReloadBus._();

  HikerDraftHotReloadBus._();

  /// 测试专用的隔离实例工厂
  factory HikerDraftHotReloadBus.forTesting() => HikerDraftHotReloadBus._();

  HikerDraftHotReloadSnapshot? _latest;
  int _revision = 0;
  bool isPreviewPageActive = false;

  HikerDraftHotReloadSnapshot? get latest => _latest;
  int get revision => _revision;

  /// 推送新草稿，返回递增后的 revision
  int publishDraft({
    required HikerRule rule,
    String? authoringRunId,
    HikerDraftEntry entry = HikerDraftEntry.home,
    String? pagePath,
    String? targetUrl,
    String keyword = '',
    int page = 1,
  }) {
    if (authoringRunId == null) AuthoringPreview.instance.supersede('hiker');
    _revision += 1;
    _latest = HikerDraftHotReloadSnapshot(
      revision: _revision,
      authoringRunId: authoringRunId,
      rule: rule,
      entry: entry,
      pagePath: pagePath,
      targetUrl: targetUrl,
      keyword: keyword,
      page: page < 1 ? 1 : page,
      updatedAt: DateTime.now(),
    );
    notifyListeners();
    return _revision;
  }

  /// 清空内存草稿状态（仅用于退出预览清理或测试重置）
  void clear() {
    _latest = null;
    _revision = 0;
    notifyListeners();
  }
}
