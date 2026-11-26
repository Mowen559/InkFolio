import 'package:flutter/material.dart';
import '../../../core/config/app_settings.dart';
import '../../../core/database/app_database.dart';
import '../../../domain/models/rule.dart';

/// 按已安装小程序独立管理多线路聚合模式页面（对齐桌面端设置体验）
class RuleAggregationManagerPage extends StatefulWidget {
  final List<HikerRule>? initialRules;

  const RuleAggregationManagerPage({super.key, this.initialRules});

  @override
  State<RuleAggregationManagerPage> createState() => _RuleAggregationManagerPageState();
}

class _RuleAggregationManagerPageState extends State<RuleAggregationManagerPage> {
  final TextEditingController _searchController = TextEditingController();
  List<HikerRule> _rules = [];
  bool _isLoading = true;
  String _query = '';

  @override
  void initState() {
    super.initState();
    AppSettings.instance.addListener(_onSettingsChanged);
    _loadRules();
  }

  @override
  void dispose() {
    AppSettings.instance.removeListener(_onSettingsChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _onSettingsChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadRules() async {
    if (widget.initialRules != null) {
      setState(() {
        _rules = List<HikerRule>.from(widget.initialRules!);
        _isLoading = false;
      });
      return;
    }
    try {
      final loaded = await AppDatabase.instance.getAllRules();
      if (!mounted) return;
      setState(() {
        _rules = loaded;
        _isLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _applyBatchEnableAll() async {
    await AppSettings.instance.setRuleAggregationOverridesBatch({
      for (final r in _rules) r.title: true,
    });
  }

  Future<void> _applyBatchVideoAnimeOnly() async {
    await AppSettings.instance.setRuleAggregationOverridesBatch({
      for (final r in _rules) r.title: AppSettings.isLikelyVideoOrAnimeRule(r),
    });
  }

  Future<void> _applyBatchDisableAll() async {
    await AppSettings.instance.setRuleAggregationOverridesBatch({
      for (final r in _rules) r.title: false,
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final q = _query.trim().toLowerCase();
    final filtered = _rules.where((r) {
      if (q.isEmpty) return true;
      return r.title.toLowerCase().contains(q) || (r.group ?? '').toLowerCase().contains(q);
    }).toList();
    final enabledCount = _rules.where((r) => AppSettings.instance.isAggregationEnabledForRule(r.title)).length;

    return Scaffold(
      appBar: AppBar(
        title: const Text('按小程序管理聚合模式'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(24),
          child: Padding(
            padding: const EdgeInsets.only(left: 16, right: 16, bottom: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '共 ${_rules.length} 个小程序，当前已开启 $enabledCount 个（仅开启项生效并直达播放）',
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
          ),
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              controller: _searchController,
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(
                hintText: '搜索小程序名称或分组...',
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                suffixIcon: _query.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear_rounded, size: 18),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _query = '');
                        },
                      )
                    : null,
                isDense: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ActionChip(
                  avatar: const Icon(Icons.bolt_rounded, size: 16),
                  label: const Text('全部开启'),
                  onPressed: _rules.isEmpty ? null : _applyBatchEnableAll,
                ),
                ActionChip(
                  avatar: const Icon(Icons.movie_filter_rounded, size: 16),
                  label: const Text('仅影视动漫开启'),
                  onPressed: _rules.isEmpty ? null : _applyBatchVideoAnimeOnly,
                ),
                ActionChip(
                  avatar: const Icon(Icons.layers_clear_rounded, size: 16),
                  label: const Text('全部关闭'),
                  onPressed: _rules.isEmpty ? null : _applyBatchDisableAll,
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : filtered.isEmpty
                    ? Center(
                        child: Text(
                          _rules.isEmpty ? '暂无已安装小程序规则' : '未找到匹配 "$_query" 的小程序',
                          style: TextStyle(color: theme.hintColor),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        itemCount: filtered.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 6),
                        itemBuilder: (ctx, i) {
                          final r = filtered[i];
                          final enabled = AppSettings.instance.isAggregationEnabledForRule(r.title);
                          final overrideVal = AppSettings.instance.getRuleAggregationOverride(r.title);
                          final groupText = (r.group ?? '').trim().isNotEmpty ? r.group!.trim() : '默认';
                          final modeNote = overrideVal == null ? '跟随全局' : (overrideVal ? '已单独开启' : '已单独关闭');
                          return Card(
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                              side: BorderSide(color: theme.dividerColor.withAlpha(55)),
                            ),
                            child: SwitchListTile(
                              title: Text(r.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                              subtitle: Text('$groupText · $modeNote', style: theme.textTheme.bodySmall),
                              value: enabled,
                              onChanged: (v) => AppSettings.instance.setRuleAggregationOverride(r.title, v),
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}
