import 'package:flutter/material.dart';
import '../../core/kernel/contribution_models.dart';
import '../../core/kernel/contribution_registry.dart';
import '../../core/kernel/slot_mount_models.dart';
import '../../domain/models/rule.dart';
import 'kernel_slot_action_runner.dart';
import 'slot_carrier_host.dart';

/// 根据插槽描述在已安装规则列表中查找对应的本地规则/小程序
HikerRule? findRuleForSlotDescriptor(
  ContributedSlotDescriptor descriptor,
  List<HikerRule> rules,
) {
  final targetRuleId = '${descriptor.target['ruleId'] ?? ''}'.trim();
  final targetAppId = '${descriptor.target['appId'] ?? descriptor.providerId}'.trim();
  for (final r in rules) {
    if (targetRuleId.isNotEmpty && r.id == targetRuleId) return r;
    if (targetAppId.isNotEmpty) {
      if (r.id == targetAppId || r.id == 'deepapp_$targetAppId') return r;
      if (r.url.startsWith('deepapp://$targetAppId')) return r;
    }
  }
  return null;
}

/// 解析当前唯一激活的 `home.surface` 对应的本地规则（未设置或为非规则载体时返回 `null`）
///
/// 冷启动期间 `DslAppRepository.syncContributions()` 可能尚未完成注册作者轨插槽，
/// 此时若 `activeHomeSurfaceKey` 已就绪且未被禁用，直接按 `<providerId>::<slotId>`
/// 中的 `providerId` 匹配已读取的本地规则列表，杜绝冷启动回落到上一次打开的小程序。
HikerRule? resolveActiveHomeSurfaceRule(List<HikerRule> rules) {
  final ext = ContributionRegistry.instance.extensions;
  final active = ext.resolveActiveHomeSurface();
  if (active != null) {
    if (SlotCarrier.fromKey(active.carrier) == SlotCarrier.webBundle) return null;
    return findRuleForSlotDescriptor(active, rules);
  }
  final key = ext.activeHomeSurfaceKey?.trim() ?? '';
  if (key.isEmpty || !ext.isSlotEnabled(key)) return null;
  final isAlreadyRegistered = ext.allRegisteredSlots.any((s) => s.uniqueKey == key);
  if (isAlreadyRegistered) return null;
  final providerId = key.split('::').first.trim();
  if (providerId.isEmpty) return null;
  for (final r in rules) {
    if (r.id == providerId || r.id == 'deepapp_$providerId') return r;
    if (r.url.startsWith('deepapp://$providerId')) return r;
  }
  return null;
}

/// 主页 `home.surface` 单选宿主（零多余切换条）：
/// - 若已设置的主页是本地小程序规则，`home_page` 会直接作为首屏小程序打开，本组件 100% 透传 `fallback`；
/// - 当用户在运行中于「插槽管理」切换默认主页规则时，自动回调 [onSwitchRule] 立即切换主页；
/// - 仅当激活项是非规则载体（如编译前端包 `webBundle`）时，直接全屏承载该插槽内容。
class HomeSurfaceSlotHost extends StatefulWidget {
  final Widget fallback;
  final List<HikerRule> rules;
  final String? currentRuleId;
  final ValueChanged<HikerRule>? onSwitchRule;

  const HomeSurfaceSlotHost({
    super.key,
    required this.fallback,
    this.rules = const [],
    this.currentRuleId,
    this.onSwitchRule,
  });

  @override
  State<HomeSurfaceSlotHost> createState() => _HomeSurfaceSlotHostState();
}

class _HomeSurfaceSlotHostState extends State<HomeSurfaceSlotHost> {
  String? _lastSyncedHomeKey;
  bool _pendingSwitchScheduled = false;

  @override
  void initState() {
    super.initState();
    _lastSyncedHomeKey = ContributionRegistry.instance.extensions.activeHomeSurfaceKey;
    UserSlotMountStore.instance.ensureLoaded();
  }

  void _syncHomeRuleIfChanged(String? nextKey) {
    if (nextKey == _lastSyncedHomeKey) return;
    if (widget.onSwitchRule == null || nextKey == null || nextKey.isEmpty) {
      _lastSyncedHomeKey = nextKey;
      return;
    }
    if (widget.rules.isEmpty) return;
    final matchedRule = resolveActiveHomeSurfaceRule(widget.rules);
    if (matchedRule == null) return;
    _lastSyncedHomeKey = nextKey;
    if (matchedRule.id == widget.currentRuleId || _pendingSwitchScheduled) return;
    _pendingSwitchScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pendingSwitchScheduled = false;
      if (!mounted) return;
      widget.onSwitchRule?.call(matchedRule);
    });
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: ContributionRegistry.instance,
      builder: (context, _) {
        final ext = ContributionRegistry.instance.extensions;
        _syncHomeRuleIfChanged(ext.activeHomeSurfaceKey);
        final active = ext.resolveActiveHomeSurface();
        if (active == null) return widget.fallback;
        final matchedRule = SlotCarrier.fromKey(active.carrier) == SlotCarrier.webBundle
            ? null
            : findRuleForSlotDescriptor(active, widget.rules);
        if (matchedRule != null) return widget.fallback;
        if (SlotCarrier.fromKey(active.carrier) == SlotCarrier.action) {
          return widget.fallback;
        }
        return SlotCarrierHost(
          descriptor: active,
          readOnlyContext: const {'surface': 'home'},
        );
      },
    );
  }
}

/// 侧边栏统一合并 `sidebar.panel` 与 `sidebar.nav` 插槽列表（按 `uniqueKey` 去重并按 `order` 排序）
List<ContributedSlotDescriptor> resolveSidebarDynamicSlots() {
  final ext = ContributionRegistry.instance.extensions;
  final seen = <String>{};
  final merged = <ContributedSlotDescriptor>[];
  for (final item in [...ext.resolveSlot('sidebar.panel'), ...ext.resolveSlot('sidebar.nav')]) {
    if (seen.add(item.uniqueKey)) merged.add(item);
  }
  merged.sort((a, b) => ext
      .effectiveOrderOf(a.uniqueKey, a.order)
      .compareTo(ext.effectiveOrderOf(b.uniqueKey, b.order)));
  return merged;
}

/// 侧边栏动态插槽统一渲染器（支持 `dsl` / `hiker` / `webBundle` / `action` 四大载体）
Widget buildSidebarDynamicSlotHost({
  required ContributedSlotDescriptor descriptor,
  required List<HikerRule> rules,
  required ValueChanged<HikerRule> onSelectRule,
}) {
  return Builder(
    builder: (ctx) => SlotCarrierHost(
      descriptor: descriptor,
      onActionTriggered: () => runKernelSlotActions(ctx, descriptor),
      onOpenHikerRule: () {
        final rid = '${descriptor.target['ruleId'] ?? descriptor.providerId}';
        for (final r in rules) {
          if (r.id == rid || r.title == descriptor.label) {
            onSelectRule(r);
            break;
          }
        }
      },
    ),
  );
}
