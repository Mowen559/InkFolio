import 'package:flutter/material.dart';
import '../../../core/database/app_database.dart';
import '../../../core/market/rule_import_service.dart';
import '../../../core/rules/rule_health_checker.dart';
import '../../../domain/models/rule.dart';

/// 规则批量测活与失效检测抽屉面板
class RuleHealthCheckSheet extends StatefulWidget {
  final List<HikerRule> rules;
  final VoidCallback? onRulesChanged;

  const RuleHealthCheckSheet({
    super.key,
    required this.rules,
    this.onRulesChanged,
  });

  static Future<void> show(
    BuildContext context, {
    required List<HikerRule> rules,
    VoidCallback? onRulesChanged,
  }) {
    final isWide = MediaQuery.sizeOf(context).width >= 640;
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      constraints: BoxConstraints(
        maxWidth: isWide ? 620 : double.infinity,
        maxHeight: MediaQuery.sizeOf(context).height * 0.88,
      ),
      builder: (_) => RuleHealthCheckSheet(rules: rules, onRulesChanged: onRulesChanged),
    );
  }

  @override
  State<RuleHealthCheckSheet> createState() => _RuleHealthCheckSheetState();
}

class _RuleHealthCheckSheetState extends State<RuleHealthCheckSheet> {
  final List<RuleHealthResult> _results = [];
  final Set<String> _deletedIds = {};
  RuleHealthCancelToken? _cancelToken;
  bool _running = false;
  int _completed = 0;
  String _filter = 'failed'; // 'failed' | 'all' | 'healthy' | 'empty'

  @override
  void initState() {
    super.initState();
    _startCheck();
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
  }

  Future<void> _startCheck() async {
    _cancelToken?.cancel();
    final token = RuleHealthCancelToken();
    setState(() {
      _cancelToken = token;
      _running = true;
      _completed = 0;
      _results.clear();
    });

    await RuleHealthChecker.checkBatch(
      widget.rules,
      concurrency: 4,
      cancelToken: token,
      onProgress: (res, done, _) {
        if (!mounted || token.isCancelled) return;
        setState(() {
          _results.add(res);
          _completed = done;
        });
      },
    );

    if (mounted && _cancelToken == token) {
      setState(() => _running = false);
    }
  }

  List<RuleHealthResult> get _filteredResults {
    return _results.where((r) {
      if (_deletedIds.contains(r.rule.id)) return false;
      switch (_filter) {
        case 'failed':
          return r.isFailed;
        case 'healthy':
          return r.status == RuleHealthStatus.healthy;
        case 'empty':
          return r.status == RuleHealthStatus.empty;
        default:
          return true;
      }
    }).toList();
  }

  Future<void> _deleteSingle(RuleHealthResult item) async {
    await AppDatabase.instance.deleteRule(item.rule.id);
    RuleImportService.changeNotifier.notifyRuleChanged();
    widget.onRulesChanged?.call();
    if (!mounted) return;
    setState(() => _deletedIds.add(item.rule.id));
  }

  Future<void> _deleteAllFailed() async {
    final targets = _results
        .where((r) => r.isFailed && !_deletedIds.contains(r.rule.id))
        .toList();
    if (targets.isEmpty) return;
    for (final item in targets) {
      await AppDatabase.instance.deleteRule(item.rule.id);
      _deletedIds.add(item.rule.id);
    }
    RuleImportService.changeNotifier.notifyRuleChanged();
    widget.onRulesChanged?.call();
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已清理 ${targets.length} 条失效/异常规则')),
    );
  }

  (String, Color) _statusBadge(RuleHealthStatus status) {
    switch (status) {
      case RuleHealthStatus.healthy:
        return ('正常', Colors.green);
      case RuleHealthStatus.empty:
        return ('空数据', Colors.orange);
      case RuleHealthStatus.timeout:
        return ('超时', Colors.deepOrange);
      case RuleHealthStatus.error:
        return ('异常', Colors.red);
      case RuleHealthStatus.skipped:
        return ('跳过', Colors.grey);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final total = widget.rules.length;
    final failedCount = _results.where((r) => r.isFailed && !_deletedIds.contains(r.rule.id)).length;
    final healthyCount = _results.where((r) => r.status == RuleHealthStatus.healthy).length;
    final list = _filteredResults;

    return SafeArea(
      child: Container(
        decoration: BoxDecoration(
          color: theme.scaffoldBackgroundColor,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 8),
              child: Row(
                children: [
                  const Icon(Icons.health_and_safety_rounded, size: 22),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('规则失效检测', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                        Text(
                          _running
                              ? '检测中 $_completed / $total · 正常 $healthyCount · 异常 $failedCount'
                              : '检测完成 $_completed / $total · 正常 $healthyCount · 异常 $failedCount',
                          style: TextStyle(fontSize: 12, color: theme.hintColor),
                        ),
                      ],
                    ),
                  ),
                  if (_running)
                    TextButton(
                      onPressed: () {
                        _cancelToken?.cancel();
                        setState(() => _running = false);
                      },
                      child: const Text('停止'),
                    )
                  else
                    TextButton(onPressed: _startCheck, child: const Text('重测')),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            if (_running && total > 0)
              LinearProgressIndicator(value: _completed / total, minHeight: 2.5),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 6,
                      children: [
                        ChoiceChip(
                          label: Text('异常/空 ($failedCount)'),
                          selected: _filter == 'failed',
                          onSelected: (_) => setState(() => _filter = 'failed'),
                        ),
                        ChoiceChip(
                          label: Text('全部 (${_results.length})'),
                          selected: _filter == 'all',
                          onSelected: (_) => setState(() => _filter = 'all'),
                        ),
                        ChoiceChip(
                          label: Text('正常 ($healthyCount)'),
                          selected: _filter == 'healthy',
                          onSelected: (_) => setState(() => _filter = 'healthy'),
                        ),
                      ],
                    ),
                  ),
                  if (failedCount > 0 && !_running)
                    FilledButton.tonalIcon(
                      onPressed: _deleteAllFailed,
                      icon: const Icon(Icons.delete_sweep_rounded, size: 16),
                      label: const Text('清理异常'),
                    ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: list.isEmpty
                  ? Center(
                      child: Text(
                        _running ? '正在并发探测规则可用性...' : '当前筛选下无记录',
                        style: TextStyle(color: theme.hintColor, fontSize: 13),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      itemCount: list.length,
                      separatorBuilder: (_, __) => const Divider(height: 1, indent: 16, endIndent: 16),
                      itemBuilder: (ctx, idx) {
                        final item = list[idx];
                        final (label, color) = _statusBadge(item.status);
                        return ListTile(
                          dense: true,
                          title: Text(
                            item.rule.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                          ),
                          subtitle: Text(
                            '${item.message} · ${item.latencyMs}ms',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                          ),
                          leading: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                            decoration: BoxDecoration(
                              color: color.withOpacity(0.12),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: color)),
                          ),
                          trailing: item.isFailed
                              ? IconButton(
                                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                                  tooltip: '删除规则',
                                  onPressed: () => _deleteSingle(item),
                                )
                              : null,
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
