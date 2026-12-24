import 'package:flutter/material.dart';
import '../../domain/models/rule.dart';
import '../pages/market_page.dart';
import 'capability_registry_sidebar_pane.dart';

/// 侧边栏「能力底座」双页签容器：`已安装` ｜ `仓库获取`
/// 将原本独立的「规则仓库 → 能力底座」分类内聚到此处，消除来回跳转。
class CapabilityRegistryTabbedPane extends StatefulWidget {
  final List<HikerRule> allRawRules;
  final VoidCallback onRefreshRules;
  final ValueChanged<HikerRule>? onOpenRule;

  const CapabilityRegistryTabbedPane({
    super.key,
    required this.allRawRules,
    required this.onRefreshRules,
    this.onOpenRule,
  });

  @override
  State<CapabilityRegistryTabbedPane> createState() =>
      _CapabilityRegistryTabbedPaneState();
}

class _CapabilityRegistryTabbedPaneState
    extends State<CapabilityRegistryTabbedPane> {
  int _tab = 0; // 0: 已安装 | 1: 仓库获取

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
          child: SizedBox(
            width: double.infinity,
            child: SegmentedButton<int>(
              key: const ValueKey('capabilities_mode_tabs'),
              showSelectedIcon: false,
              style: const ButtonStyle(visualDensity: VisualDensity.compact),
              segments: const [
                ButtonSegment(value: 0, label: Text('已安装')),
                ButtonSegment(value: 1, label: Text('仓库获取')),
              ],
              selected: {_tab},
              onSelectionChanged: (s) => setState(() => _tab = s.first),
            ),
          ),
        ),
        Expanded(
          child: _tab == 0
              ? CapabilityRegistrySidebarPane(
                  allRawRules: widget.allRawRules,
                  onRefreshRules: widget.onRefreshRules,
                  onOpenRule: widget.onOpenRule,
                  onOpenMarketCapabilities: () => setState(() => _tab = 1),
                )
              : MarketPage(
                  embedded: true,
                  scope: MarketRuleScope.capabilities,
                  hidePlazaTab: true,
                  hideSourceConfigButton: true,
                  embeddedTitle: '',
                  onOpenRule: (rule) {
                    widget.onRefreshRules();
                    widget.onOpenRule?.call(rule);
                  },
                ),
        ),
      ],
    );
  }
}
