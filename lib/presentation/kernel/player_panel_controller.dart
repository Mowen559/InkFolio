import 'package:flutter/material.dart';
import '../../core/kernel/contribution_models.dart';
import '../../core/kernel/contribution_registry.dart';
import '../../core/kernel/slot_mount_models.dart';
import 'kernel_slot_bar.dart';
import 'slot_carrier_host.dart';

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
    final mode = SlotPresentation.fromKey(slot.presentation);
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

  Future<void> showModalDialog(
    BuildContext context,
    ContributedSlotDescriptor slot, {
    Map<String, dynamic> readOnlyContext = const {},
  }) {
    return showDialog<void>(
      context: context,
      builder: (dialogCtx) => Dialog(
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: SizedBox(
          width: 460,
          height: (MediaQuery.sizeOf(dialogCtx).height * 0.72).clamp(320.0, 560.0),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 8, 8),
                child: Row(
                  children: [
                    Icon(KernelSlotBar.resolveSlotIcon(slot.icon), size: 18),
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
            final videoWidth = showSplit
                ? (constraints.maxWidth - PlayerSlotPresentationController.sidePanelWidth)
                    .clamp(320.0, constraints.maxWidth)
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
                  width: PlayerSlotPresentationController.sidePanelWidth,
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
        return Positioned(
          left: 16,
          right: 16,
          bottom: 78,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520, maxHeight: 220),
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
                          Icon(KernelSlotBar.resolveSlotIcon(slot.icon),
                              size: 16, color: Colors.white70),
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
                        height: 170,
                        child: SlotCarrierHost(
                          descriptor: slot,
                          readOnlyContext: ctrl.danmakuContext,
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

/// 播放器底部 / 音频快捷栏 4 个预留插槽条（未挂载时占用 `0px`，挂载后自动显现）
class PlayerBottomReservedSlotsBar extends StatelessWidget {
  final String mediaType;
  final Color iconColor;

  const PlayerBottomReservedSlotsBar({
    super.key,
    this.mediaType = 'video',
    this.iconColor = Colors.white,
  });

  @override
  Widget build(BuildContext context) {
    final ctx = <String, dynamic>{'mediaType': mediaType};
    final allowSide = mediaType != 'audio';
    return AnimatedBuilder(
      animation: ContributionRegistry.instance,
      builder: (context, _) {
        final ext = ContributionRegistry.instance.extensions;
        final items = <ContributedSlotDescriptor>[];
        for (final slotName in kPlayerBottomReservedSlots) {
          final found = ext.resolveSlot(slotName, evalContext: ctx);
          if (found.isNotEmpty) items.add(found.first);
        }
        if (items.isEmpty) return const SizedBox.shrink();
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final desc in items)
              IconButton(
                key: ValueKey('bottom_slot_${desc.slot}'),
                icon: Icon(KernelSlotBar.resolveSlotIcon(desc.icon),
                    color: iconColor, size: 20),
                tooltip: desc.label.isNotEmpty ? desc.label : desc.providerId,
                padding: const EdgeInsets.all(6),
                constraints: const BoxConstraints(),
                onPressed: () => PlayerSlotPresentationController.instance
                    .openSlot(
                  context,
                  desc,
                  readOnlyContext: ctx,
                  allowSidePanel: allowSide,
                ),
              ),
            const SizedBox(width: 4),
          ],
        );
      },
    );
  }
}
