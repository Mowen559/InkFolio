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
              ),
            ),
          ),
          _buildBatchActionBar(theme),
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
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                        itemCount: filtered.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (ctx, i) {
                          final r = filtered[i];
                          final enabled = AppSettings.instance.isAggregationEnabledForRule(r.title);
                          final overrideVal = AppSettings.instance.getRuleAggregationOverride(r.title);
                          final groupText = (r.group ?? '').trim().isNotEmpty ? r.group!.trim() : '默认';
                          final modeNote = overrideVal == null ? '跟随全局' : (overrideVal ? '已单独开启' : '已单独关闭');
                          return Card(
                            elevation: 0,
                            margin: EdgeInsets.zero,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                              side: BorderSide(color: theme.dividerColor.withAlpha(55)),
                            ),
                            child: SwitchListTile(
                              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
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

  Widget _buildBatchActionBar(ThemeData theme) {
    final disabled = _rules.isEmpty;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
      child: Row(
        children: [
          Expanded(
            flex: 4,
            child: _buildBatchButton(
              theme: theme,
              icon: Icons.bolt_rounded,
              label: '全部开启',
              onPressed: disabled ? null : _applyBatchEnableAll,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 6,
            child: _buildBatchButton(
              theme: theme,
              icon: Icons.movie_filter_rounded,
              label: '仅影视动漫开启',
              highlighted: true,
              onPressed: disabled ? null : _applyBatchVideoAnimeOnly,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 4,
            child: _buildBatchButton(
              theme: theme,
              icon: Icons.layers_clear_rounded,
              label: '全部关闭',
              onPressed: disabled ? null : _applyBatchDisableAll,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBatchButton({
    required ThemeData theme,
    required IconData icon,
    required String label,
    required VoidCallback? onPressed,
    bool highlighted = false,
  }) {
    final primary = theme.colorScheme.primary;
    return SizedBox(
      height: 36,
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          backgroundColor: highlighted ? primary.withAlpha(20) : null,
          foregroundColor: highlighted ? primary : theme.colorScheme.onSurface,
          side: BorderSide(color: highlighted ? primary.withAlpha(110) : theme.dividerColor.withAlpha(80)),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: primary),
              const SizedBox(width: 4),
              Text(label, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }
}
