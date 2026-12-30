import 'package:flutter/material.dart';
import '../../core/kernel/contribution_models.dart';
import '../../core/kernel/contribution_registry.dart';
import '../../core/kernel/custom_slot_models.dart';
import '../../core/kernel/host_slot_context_hub.dart';
import '../../core/kernel/slot_mount_models.dart';
import 'kernel_slot_action_runner.dart';
import 'slot_carrier_host.dart';
import 'slot_icon_view.dart';

export 'player_bottom_reserved_slots_bar.dart';

/// 播放器底部预留的 4 个可扩展插槽位置
const List<String> kPlayerBottomReservedSlots = [
  'player.bottomBar.slot1',
  'player.bottomBar.slot2',
  'player.bottomBar.slot3',
  'player.bottomBar.slot4',
];

/// 播放器插槽呈现控制器：
/// - `sidePanel`（侧边分屏）：宽屏时挤占视频舞台宽度并排显示，绝不遮盖视频画面；窄屏退化为底部抽屉；
/// - `modal`（居中弹窗）：带遮罩与圆角卡片的居中对话框；
/// - `danmakuBar`（弹幕式浮窗）：贴靠画面底部的半透明胶囊浮窗，轻巧不挡主体画面。
class PlayerSlotPresentationController extends ChangeNotifier {
  PlayerSlotPresentationController._();
  static final PlayerSlotPresentationController instance =
      PlayerSlotPresentationController._();

  static const double sidePanelWidth = 390.0;
  static const double wideSplitBreakpoint = 840.0;

  List<ContributedSlotDescriptor> _sideSlots = const [];
  int _activeSideIndex = 0;
  Map<String, dynamic> _sideContext = const {};

  ContributedSlotDescriptor? _danmakuSlot;
  Map<String, dynamic> _danmakuContext = const {};

  bool get hasSidePanel => _sideSlots.isNotEmpty;
  List<ContributedSlotDescriptor> get sideSlots => List.unmodifiable(_sideSlots);
  int get activeSideIndex => _activeSideIndex;
  Map<String, dynamic> get sideContext => _sideContext;

  ContributedSlotDescriptor? get danmakuSlot => _danmakuSlot;
  Map<String, dynamic> get danmakuContext => _danmakuContext;

  void selectSideIndex(int index) {
    if (index < 0 || index >= _sideSlots.length) return;
    _activeSideIndex = index;
    notifyListeners();
  }

  void closeSidePanel() {
    if (_sideSlots.isEmpty) return;
    _sideSlots = const [];
    _activeSideIndex = 0;
    notifyListeners();
  }

  void closeDanmakuBar() {
    if (_danmakuSlot == null) return;
    _danmakuSlot = null;
    notifyListeners();
  }

  void clearAll() {
    if (_sideSlots.isEmpty && _danmakuSlot == null) return;
    _sideSlots = const [];
    _activeSideIndex = 0;
    _danmakuSlot = null;
    notifyListeners();
  }

  /// 按插槽自身声明的 `presentation`（侧边分屏 / 居中弹窗 / 弹幕式浮窗）打开扩展
  Future<void> openSlot(
    BuildContext context,
    ContributedSlotDescriptor slot, {
    Map<String, dynamic> readOnlyContext = const {},
    bool allowSidePanel = true,
  }) async {
    var mode = SlotPresentation.fromKey(slot.presentation);
    if (mode == SlotPresentation.sidePanel && slot.slot.startsWith('custom.')) {
      final customDef = UserCustomSlotStore.instance.findById(slot.slot);
      if (customDef != null && customDef.presentation != SlotPresentation.sidePanel) {
        mode = customDef.presentation;
      }
    }
    if (mode == SlotPresentation.danmakuBar) {
      if (_danmakuSlot?.uniqueKey == slot.uniqueKey) {
        closeDanmakuBar();
      } else {
        _danmakuSlot = slot;
        _danmakuContext = readOnlyContext;
        notifyListeners();
      }
      return;
    }
    if (mode == SlotPresentation.modal || !allowSidePanel) {
      await showModalDialog(context, slot, readOnlyContext: readOnlyContext);
      return;
    }
    await toggleSidePanel(
      context,
      slots: [slot],
      readOnlyContext: readOnlyContext,
      compactFallback: (ctx, slots, rc) =>
          showModalDialog(ctx, slots.first, readOnlyContext: rc),
    );
  }

  Future<void> toggleSidePanel(
    BuildContext context, {
    required List<ContributedSlotDescriptor> slots,
    Map<String, dynamic> readOnlyContext = const {},
    Future<void> Function(BuildContext, List<ContributedSlotDescriptor>, Map<String, dynamic>)?
        compactFallback,
  }) async {
    if (slots.isEmpty) return;
    final isWide = MediaQuery.sizeOf(context).width >= wideSplitBreakpoint;
    if (!isWide && compactFallback != null) {
      await compactFallback(context, slots, readOnlyContext);
      return;
    }
    final isSame = _sideSlots.length == slots.length &&
        _sideSlots.every((s) => slots.any((o) => o.uniqueKey == s.uniqueKey));
    if (isSame) {
      closeSidePanel();
    } else {
      _sideSlots = List<ContributedSlotDescriptor>.from(slots);
      _activeSideIndex = 0;
      _sideContext = readOnlyContext;
      notifyListeners();
    }
  }

  static double _resolveTargetDim(
    ContributedSlotDescriptor slot,
    String key, {
    required double fallback,
    required double min,
    required double max,
  }) {
    final raw = double.tryParse('${slot.target[key] ?? ''}');
    final safeMax = max < min ? min : max;
    if (raw == null || !raw.isFinite || raw <= 0) return fallback.clamp(min, safeMax);
    return raw.clamp(min, safeMax);
  }

  Future<void> showModalDialog(
    BuildContext context,
    ContributedSlotDescriptor slot, {
    Map<String, dynamic> readOnlyContext = const {},
  }) {
    final screen = MediaQuery.sizeOf(context);
    final modalW = _resolveTargetDim(slot, 'preferredWidth',
        fallback: 460, min: 280, max: (screen.width - 32).clamp(280, 900));
    final modalH = _resolveTargetDim(slot, 'preferredHeight',
        fallback: screen.height * 0.72, min: 160, max: (screen.height * 0.88).clamp(220, 820));
    return showDialog<void>(
      context: context,
      builder: (dialogCtx) => Dialog(
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: SizedBox(
          width: modalW,
          height: modalH,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 8, 8),
                child: Row(
                  children: [
                    SlotIconView(
                      icon: ContributionRegistry.instance.extensions.effectiveIconOf(slot),
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        slot.label.isNotEmpty ? slot.label : slot.providerId,
                        style: Theme.of(dialogCtx).textTheme.titleSmall,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, size: 20),
                      onPressed: () => Navigator.of(dialogCtx).maybePop(),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: SlotCarrierHost(
                  descriptor: slot,
                  readOnlyContext: readOnlyContext,
                  pushSnapshots: HostSlotContextHub.isPlayerDomainSlot(slot.slot),
                  onActionTriggered: () =>
                      runKernelSlotActions(dialogCtx, slot, readOnlyContext: readOnlyContext),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 播放器分屏重排舞台宿主：侧边栏展开时真实压缩视频宽度并排显示，绝不遮挡画面。
class PlayerSplitStageHost extends StatefulWidget {
  final Widget Function(double width, double height) stageBuilder;

  const PlayerSplitStageHost({
    super.key,
    required this.stageBuilder,
  });

  @override
  State<PlayerSplitStageHost> createState() => _PlayerSplitStageHostState();
}

class _PlayerSplitStageHostState extends State<PlayerSplitStageHost> {
  @override
  void dispose() {
    PlayerSlotPresentationController.instance.clearAll();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = PlayerSlotPresentationController.instance;
    return ListenableBuilder(
      listenable: ctrl,
      builder: (context, _) {
        return LayoutBuilder(
          builder: (context, constraints) {
            final showSplit = ctrl.hasSidePanel &&
                constraints.maxWidth >= PlayerSlotPresentationController.wideSplitBreakpoint;
            final activeSide = ctrl.sideSlots.isNotEmpty
                ? ctrl.sideSlots[ctrl.activeSideIndex.clamp(0, ctrl.sideSlots.length - 1)]
                : null;
            final panelW = activeSide != null
                ? PlayerSlotPresentationController._resolveTargetDim(
                    activeSide,
                    'preferredWidth',
                    fallback: PlayerSlotPresentationController.sidePanelWidth,
                    min: 260,
                    max: (constraints.maxWidth * 0.55).clamp(260, 640),
                  )
                : PlayerSlotPresentationController.sidePanelWidth;
            final videoWidth = showSplit
                ? (constraints.maxWidth - panelW).clamp(320.0, constraints.maxWidth)
                : constraints.maxWidth;
            final stage = Stack(
              fit: StackFit.expand,
              children: [
                widget.stageBuilder(videoWidth, constraints.maxHeight),
                const PlayerDanmakuFloatingLayer(),
              ],
            );
            if (!showSplit) return stage;
            final theme = Theme.of(context);
            return Row(
              children: [
                Expanded(child: stage),
                Container(
                  width: panelW,
                  height: constraints.maxHeight,
                  color: theme.colorScheme.surface.withOpacity(1.0),
                  child: SafeArea(
                    left: false,
                    child: _DockedSidePanelBody(ctrl: ctrl),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _DockedSidePanelBody extends StatelessWidget {
  final PlayerSlotPresentationController ctrl;

  const _DockedSidePanelBody({required this.ctrl});

  @override
  Widget build(BuildContext context) {
    final slots = ctrl.sideSlots;
    final safeIdx = ctrl.activeSideIndex.clamp(0, slots.length - 1);
    final active = slots[safeIdx];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 6),
          child: Row(
            children: [
              Expanded(
                child: slots.length == 1
                    ? Text(
                        active.label.isNotEmpty ? active.label : active.providerId,
                        style: Theme.of(context).textTheme.titleSmall,
                        overflow: TextOverflow.ellipsis,
                      )
                    : SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (var i = 0; i < slots.length; i++) ...[
                              if (i > 0) const SizedBox(width: 6),
                              ChoiceChip(
                                label: Text(slots[i].label.isNotEmpty
                                    ? slots[i].label
                                    : slots[i].providerId),
                                selected: i == safeIdx,
                                onSelected: (_) => ctrl.selectSideIndex(i),
                              ),
                            ],
                          ],
                        ),
                      ),
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded, size: 20),
                tooltip: '收起侧栏',
                onPressed: ctrl.closeSidePanel,
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: SlotCarrierHost(
            descriptor: active,
            readOnlyContext: ctrl.sideContext,
            pushSnapshots: HostSlotContextHub.isPlayerDomainSlot(active.slot),
            onActionTriggered: () =>
                runKernelSlotActions(context, active, readOnlyContext: ctrl.sideContext),
          ),
        ),
      ],
    );
  }
}

/// 独立的弹幕式浮窗层（供无侧边栏的音频舞台等直接挂载）
class PlayerDanmakuFloatingLayer extends StatelessWidget {
  const PlayerDanmakuFloatingLayer({super.key});

  @override
  Widget build(BuildContext context) {
    final ctrl = PlayerSlotPresentationController.instance;
    return ListenableBuilder(
      listenable: ctrl,
      builder: (context, _) {
        final slot = ctrl.danmakuSlot;
        if (slot == null) return const SizedBox.shrink();
        final sz = MediaQuery.sizeOf(context);
        final floatW = PlayerSlotPresentationController._resolveTargetDim(
          slot, 'preferredWidth', fallback: 520, min: 260, max: (sz.width - 32).clamp(260, 760));
        final floatH = PlayerSlotPresentationController._resolveTargetDim(
          slot, 'preferredHeight', fallback: 170, min: 68, max: (sz.height * 0.55).clamp(120, 460));
        return Positioned(
          left: 16,
          right: 16,
          bottom: 78,
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: floatW, maxHeight: floatH + 52),
              child: Material(
                color: const Color(0xD9161922),
                borderRadius: BorderRadius.circular(18),
                clipBehavior: Clip.antiAlias,
                elevation: 8,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 6, 6, 4),
                      child: Row(
                        children: [
                          SlotIconView(
                            icon: ContributionRegistry.instance.extensions.effectiveIconOf(slot),
                            size: 16,
                            color: Colors.white70,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              slot.label.isNotEmpty ? slot.label : slot.providerId,
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close_rounded,
                                size: 18, color: Colors.white70),
                            visualDensity: VisualDensity.compact,
                            onPressed: ctrl.closeDanmakuBar,
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1, color: Colors.white12),
                    Flexible(
                      child: SizedBox(
                        height: floatH,
                        child: SlotCarrierHost(
                          descriptor: slot,
                          readOnlyContext: ctrl.danmakuContext,
                          pushSnapshots: HostSlotContextHub.isPlayerDomainSlot(slot.slot),
                          onActionTriggered: () =>
                              runKernelSlotActions(context, slot, readOnlyContext: ctrl.danmakuContext),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
