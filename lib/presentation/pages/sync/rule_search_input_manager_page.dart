import 'package:flutter/material.dart';
import '../../../core/config/app_settings.dart';
import '../../../core/database/app_database.dart';
import '../../../core/device/device_profile.dart';
import '../../../domain/models/rule.dart';

/// 隐藏小程序自带搜索框管理页（全局默认策略 + 按单个小程序独立控制三态开关）
class RuleSearchInputManagerPage extends StatefulWidget {
  final List<HikerRule>? initialRules;

  const RuleSearchInputManagerPage({super.key, this.initialRules});

  @override
  State<RuleSearchInputManagerPage> createState() => _RuleSearchInputManagerPageState();
}

class _RuleSearchInputManagerPageState extends State<RuleSearchInputManagerPage> {
  final TextEditingController _searchController = TextEditingController();
  List<HikerRule> _rules = [];
  bool _isLoading = true;
  String _query = '';

  @override
  void initState() {
    super.initState();
    AppSettings.instance.addListener(_onChanged);
    _loadRules();
  }

  @override
  void dispose() {
    AppSettings.instance.removeListener(_onChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _onChanged() {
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final settings = AppSettings.instance;
    final isTv = DeviceProfile.isTv(context);
    final q = _query.trim().toLowerCase();
    final filtered = _rules.where((r) {
      if (q.isEmpty) return true;
      return r.title.toLowerCase().contains(q) || (r.group ?? '').toLowerCase().contains(q);
    }).toList();

    return Scaffold(
      appBar: AppBar(title: const Text('小程序自带搜索框控制')),
      body: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: isTv ? 1040 : 920),
          child: CustomScrollView(
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Card(
                        elevation: 0,
                        color: theme.colorScheme.surfaceContainerLow,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        child: SwitchListTile(
                          title: const Text('默认隐藏小程序自带搜索框', style: TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: const Text('关闭后全端保留规则自带搜索框；开启时可对下方指定小程序单独保留（如多源聚合类规则）'),
                          value: settings.hideRuleSearchInput,
                          onChanged: (v) => settings.setHideRuleSearchInput(v),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: _rules.isEmpty
                                ? null
                                : () => settings.setRuleHideSearchOverridesBatch({
                                      for (final r in _rules) r.title: null,
                                    }),
                            icon: const Icon(Icons.restart_alt_rounded, size: 17),
                            label: const Text('全部跟随全局'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _rules.isEmpty
                                ? null
                                : () => settings.setRuleHideSearchOverridesBatch({
                                      for (final r in _rules) r.title: false,
                                    }),
                            icon: const Icon(Icons.search_rounded, size: 17),
                            label: const Text('全部保留自带搜索框'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _searchController,
                        onChanged: (v) => setState(() => _query = v),
                        decoration: InputDecoration(
                          hintText: '搜索小程序名称或分组...',
                          prefixIcon: const Icon(Icons.search_rounded, size: 20),
                          isDense: true,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_isLoading)
                const SliverFillRemaining(child: Center(child: CircularProgressIndicator()))
              else if (filtered.isEmpty)
                const SliverFillRemaining(child: Center(child: Text('暂无匹配的小程序规则')))
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  sliver: SliverList.separated(
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, index) {
                      final rule = filtered[index];
                      final overrideVal = settings.getRuleHideSearchOverride(rule.title);
                      final effectiveHidden = settings.isHideRuleSearchInputForRule(rule.title);
                      return Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: theme.dividerColor.withAlpha(70)),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(rule.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                                  const SizedBox(height: 2),
                                  Text(
                                    overrideVal == null
                                        ? '当前：跟随全局（${effectiveHidden ? "隐藏自带搜索框" : "保留自带搜索框"}）'
                                        : (overrideVal ? '已单独设为：隐藏自带搜索框' : '已单独设为：保留自带搜索框'),
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: overrideVal == false ? theme.colorScheme.primary : theme.hintColor,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (overrideVal != null)
                              TextButton(
                                onPressed: () => settings.setRuleHideSearchOverride(rule.title, null),
                                child: const Text('恢复跟随', style: TextStyle(fontSize: 12)),
                              ),
                            Switch(
                              value: effectiveHidden,
                              onChanged: (v) => settings.setRuleHideSearchOverride(rule.title, v),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
