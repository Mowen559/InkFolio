import 'package:flutter/material.dart';
import '../../core/dsl/dsl_app_repository.dart';
import '../../core/kernel/contribution_models.dart';
import '../../core/kernel/contribution_registry.dart';
import '../../core/kernel/custom_slot_models.dart';
import '../../core/kernel/host_slot_context_hub.dart';
import '../../core/kernel/slot_mount_models.dart';
import '../../domain/models/rule.dart';
import '../dsl/deep_app_host_page.dart';
import 'domain_custom_slots_host.dart';
import 'kernel_slot_action_runner.dart';
import 'kernel_slot_bar.dart';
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

  void _scheduleHostContextSync(Brightness brightness) {
    HikerRule? currentRule;
    final rid = widget.currentRuleId?.trim() ?? '';
    if (rid.isNotEmpty) {
      for (final r in widget.rules) {
        if (r.id == rid) {
          currentRule = r;
          break;
        }
      }
    }
    final nextBrightness = brightness == Brightness.dark ? 'dark' : 'light';
    final nextRuleId = currentRule?.id ?? rid;
    final nextRuleTitle = currentRule?.title ?? '';
    final hub = HostSlotContextHub.instance;
    if (hub.surface == 'home' &&
        hub.currentRuleId == nextRuleId &&
        hub.currentRuleTitle == nextRuleTitle &&
        hub.themeBrightness == nextBrightness) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      HostSlotContextHub.instance.updateHostContext(
        surface: 'home',
        currentRuleId: nextRuleId,
        currentRuleTitle: nextRuleTitle,
        themeBrightness: nextBrightness,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    _scheduleHostContextSync(brightness);
    final listenable = Listenable.merge([
      ContributionRegistry.instance,
      UserCustomSlotStore.instance,
    ]);
    return AnimatedBuilder(
      animation: listenable,
      builder: (context, _) {
        final ext = ContributionRegistry.instance.extensions;
        _syncHomeRuleIfChanged(ext.activeHomeSurfaceKey);
        final active = ext.resolveActiveHomeSurface();
        final Widget baseView;
        if (active == null) {
          baseView = widget.fallback;
        } else {
          final matchedRule = SlotCarrier.fromKey(active.carrier) == SlotCarrier.webBundle
              ? null
              : findRuleForSlotDescriptor(active, widget.rules);
          if (matchedRule != null ||
              SlotCarrier.fromKey(active.carrier) == SlotCarrier.action) {
            baseView = widget.fallback;
          } else {
            baseView = SlotCarrierHost(
              descriptor: active,
              readOnlyContext: {
                'surface': 'home',
                'host': HostSlotContextHub.instance.buildHostSnapshot(),
              },
            );
          }
        }
        final homeCtx = {
          'surface': 'home',
          'host': HostSlotContextHub.instance.buildHostSnapshot(),
        };
        final quickActions = ext.resolveSlot('home.quickActions', evalContext: homeCtx);
        final homeWidgets = ext.resolveSlot('home.widgets', evalContext: homeCtx);
        final hasHomeCustom = resolveEnabledDomainCustomMounts(
          CustomSlotDomainKey.home,
          evalContext: const {'surface': 'home'},
        ).isNotEmpty;
        if (!hasHomeCustom && quickActions.isEmpty && homeWidgets.isEmpty) return baseView;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (quickActions.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                child: KernelSlotBar(slotName: 'home.quickActions', evalContext: homeCtx),
              ),
            Expanded(child: baseView),
            if (homeWidgets.isNotEmpty)
              SizedBox(
                height: 168,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  itemCount: homeWidgets.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 10),
                  itemBuilder: (_, i) {
                    final pw = int.tryParse('${homeWidgets[i].target['preferredWidth'] ?? 280}') ?? 280;
                    return SizedBox(
                      width: pw > 0 ? pw.toDouble() : 280,
                      child: Card(
                        clipBehavior: Clip.antiAlias,
                        child: SlotCarrierHost(descriptor: homeWidgets[i], readOnlyContext: homeCtx),
                      ),
                    );
                  },
                ),
              ),
            if (hasHomeCustom)
              const DomainCustomSlotsHost(
                domain: CustomSlotDomainKey.home,
                readOnlyContext: {'surface': 'home'},
              ),
          ],
        );
      },
    );
  }
}

/// 侧边栏统一合并 `sidebar.panel`、`sidebar.nav` 与侧栏域已启用的 `custom.*` 插槽（按 `uniqueKey` 去重并按 `order` 排序）
List<ContributedSlotDescriptor> resolveSidebarDynamicSlots() {
  final ext = ContributionRegistry.instance.extensions;
  final seen = <String>{};
  final merged = <ContributedSlotDescriptor>[];
  final customItems = <ContributedSlotDescriptor>[
    for (final cs in UserCustomSlotStore.instance.slotsForDomain(CustomSlotDomainKey.sidebar.key))
      if (cs.enabled) ...ext.resolveSlot(cs.id),
  ];
  for (final item in [
    ...ext.resolveSlot('sidebar.panel'),
    ...ext.resolveSlot('sidebar.nav'),
    ...customItems,
  ]) {
    if (seen.add(item.uniqueKey)) merged.add(item);
  }
  merged.sort((a, b) => ext
      .effectiveOrderOf(a.uniqueKey, a.order)
      .compareTo(ext.effectiveOrderOf(b.uniqueKey, b.order)));
  return merged;
}

/// 判断侧边栏动态槽位是否声明直达全屏页面（兼容 `page` / `fullscreen`）
bool isSidebarFullscreenSlot(ContributedSlotDescriptor descriptor) {
  final raw = '${descriptor.presentation.isNotEmpty ? descriptor.presentation : (descriptor.target['presentation'] ?? '')}'
      .trim()
      .toLowerCase();
  final targetRaw = '${descriptor.target['presentation'] ?? ''}'.trim().toLowerCase();
  return raw == 'page' || raw == 'fullscreen' || targetRaw == 'page' || targetRaw == 'fullscreen';
}

/// 侧边栏全屏态动态槽位导航器（调用前建议先捕获 `NavigatorState`，再关闭抽屉以免 `context` 卸载）
Future<void> openSidebarFullscreenSlot({
  required NavigatorState navigator,
  required BuildContext context,
  required ContributedSlotDescriptor descriptor,
  required List<HikerRule> rules,
  required ValueChanged<HikerRule> onSelectRule,
}) async {
  final effectiveCarrier = (descriptor.carrier == 'action' &&
          (descriptor.entryPage?.trim().isNotEmpty ?? false))
      ? 'dsl'
      : descriptor.carrier.trim().toLowerCase();
  if (effectiveCarrier == 'hiker') {
    final rid = '${descriptor.target['ruleId'] ?? descriptor.providerId}';
    for (final r in rules) {
      if (r.id == rid || r.title == descriptor.label) {
        onSelectRule(r);
        return;
      }
    }
    return;
  }
  if (effectiveCarrier == 'dsl') {
    final appId = '${descriptor.target['appId'] ?? descriptor.providerId}'.trim();
    final pkg = await DslAppRepository.resolveAppById(appId);
    if (pkg == null) return;
    final page = (descriptor.entryPage ?? descriptor.target['entryPage']?.toString() ?? '').trim();
    await navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => DeepAppHostPage(
          pkg: pkg,
          initialPage: page.isNotEmpty ? page : pkg.entryPage,
        ),
      ),
    );
    return;
  }
  if (effectiveCarrier == 'webbundle') {
    final title = descriptor.label.isNotEmpty ? descriptor.label : descriptor.providerId;
    await navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text(title)),
          body: SlotCarrierHost(
            descriptor: descriptor,
            readOnlyContext: {
              'surface': 'fullscreen',
              'host': HostSlotContextHub.instance.buildHostSnapshot(),
            },
          ),
        ),
      ),
    );
    return;
  }
  if (context.mounted) {
    await runKernelSlotActions(context, descriptor);
  }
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
      readOnlyContext: {
        'surface': 'sidebar',
        'host': HostSlotContextHub.instance.buildHostSnapshot(),
      },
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
