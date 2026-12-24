import 'package:flutter/material.dart';
import '../../core/kernel/contribution_models.dart';
import '../../core/kernel/contribution_registry.dart';
import '../../core/kernel/slot_mount_models.dart';
import 'slot_carrier_host.dart';
import 'player_panel_controller.dart';

export '../../core/kernel/player_slot_bridge.dart';
export 'kernel_slot_bar.dart';
export 'player_panel_controller.dart';

typedef PlayerOverlayBuilder = Widget Function(
  BuildContext context, {
  required bool overDarkVideo,
  required bool showTopStatusPill,
  required bool controlsVisible,
  required Map<String, dynamic> evalContext,
});

typedef PlayerOverlayLegacyFallback = bool Function(
  List<ContributedSlotDescriptor> allSlots,
);

class _OverlayRegistration {
  final PlayerOverlayBuilder builder;
  final PlayerOverlayLegacyFallback? legacyActive;
  final String? fallbackWhenProviderId;

  const _OverlayRegistration({
    required this.builder,
    this.legacyActive,
    this.fallbackWhenProviderId,
  });
}

/// 播放器中立浮层适配器注册表（零内置业务依赖）
///
/// 仅当外部插件在 `player.overlay` 声明了对应 `component.id`，
/// 或旧版缓存包已安装但尚未升级声明时（由插件侧注册的 `legacyActive` 判定），
/// 才会真正构建浮层 Widget；未安装时组件树零挂载。
class PlayerOverlayAdapterRegistry {
  PlayerOverlayAdapterRegistry._();
  static final PlayerOverlayAdapterRegistry instance =
      PlayerOverlayAdapterRegistry._();

  final Map<String, _OverlayRegistration> _adapters = {};

  void register(
    String id,
    PlayerOverlayBuilder builder, {
    String? fallbackWhenProviderId,
    PlayerOverlayLegacyFallback? legacyActive,
  }) {
    _adapters[id] = _OverlayRegistration(
      builder: builder,
      fallbackWhenProviderId: fallbackWhenProviderId,
      legacyActive: legacyActive,
    );
  }

  void unregister(String id) => _adapters.remove(id);

  Widget? buildById(
    String id,
    BuildContext context, {
    required bool overDarkVideo,
    required bool showTopStatusPill,
    required bool controlsVisible,
    required Map<String, dynamic> evalContext,
  }) {
    final reg = _adapters[id];
    if (reg == null) return null;
    return reg.builder(
      context,
      overDarkVideo: overDarkVideo,
      showTopStatusPill: showTopStatusPill,
      controlsVisible: controlsVisible,
      evalContext: evalContext,
    );
  }

  List<String> resolveLegacyFallbackIds(
    List<ContributedSlotDescriptor> allSlots,
    Set<String> explicitOverlayIds,
  ) {
    final matched = <String>[];
    _adapters.forEach((id, reg) {
      if (explicitOverlayIds.contains(id)) return;
      final providerId = reg.fallbackWhenProviderId;
      if (providerId == null) return;
      final hasProvider = allSlots.any((s) => s.providerId == providerId);
      final hasExplicit = allSlots.any(
        (s) => s.providerId == providerId && s.slot == 'player.overlay',
      );
      if (hasProvider && !hasExplicit && (reg.legacyActive?.call(allSlots) ?? true)) {
        matched.add(id);
      }
    });
    return matched;
  }

  @visibleForTesting
  void clearForTest() => _adapters.clear();
}

/// 播放器中立 `player.overlay` 插槽宿主（替代硬编码业务浮层）
class PlayerOverlaySlotHost extends StatelessWidget {
  final String mediaType;
  final bool overDarkVideo;
  final bool showTopStatusPill;
  final bool controlsVisible;
  final Map<String, dynamic> evalContext;

  const PlayerOverlaySlotHost({
    super.key,
    required this.mediaType,
    this.overDarkVideo = true,
    this.showTopStatusPill = false,
    this.controlsVisible = true,
    this.evalContext = const {},
  });

  @override
  Widget build(BuildContext context) {
    final ctx = <String, dynamic>{'mediaType': mediaType, ...evalContext};
    return AnimatedBuilder(
      animation: ContributionRegistry.instance,
      builder: (context, _) {
        final ext = ContributionRegistry.instance.extensions;
        final items = ext.resolveSlot('player.overlay', evalContext: ctx);
        final explicitIds = <String>{};
        final layers = <Widget>[];

        for (final desc in items) {
          final comp = desc.component;
          if (comp != null && comp['type'] == 'builtinOverlay') {
            final adapterId = '${comp['id'] ?? ''}'.trim();
            if (adapterId.isNotEmpty) {
              explicitIds.add(adapterId);
              final built = PlayerOverlayAdapterRegistry.instance.buildById(
                adapterId,
                context,
                overDarkVideo: overDarkVideo,
                showTopStatusPill: showTopStatusPill,
                controlsVisible: controlsVisible,
                evalContext: ctx,
              );
              if (built != null) layers.add(built);
              continue;
            }
          }
          if (SlotCarrier.fromKey(desc.carrier) != SlotCarrier.action) {
            layers.add(SlotCarrierHost(descriptor: desc, readOnlyContext: ctx));
          }
        }

        final legacyIds = PlayerOverlayAdapterRegistry.instance
            .resolveLegacyFallbackIds(ext.allRegisteredSlots, explicitIds);
        for (final id in legacyIds) {
          final built = PlayerOverlayAdapterRegistry.instance.buildById(
            id,
            context,
            overDarkVideo: overDarkVideo,
            showTopStatusPill: showTopStatusPill,
            controlsVisible: controlsVisible,
            evalContext: ctx,
          );
          if (built != null) layers.add(built);
        }

        if (layers.isEmpty) return const SizedBox.shrink();
        if (layers.length == 1) return layers.first;
        return Stack(fit: StackFit.expand, children: layers);
      },
    );
  }
}

/// 仅在存在 `player.sidePanel` 插槽挂载项时显示的中立开关按钮
class PlayerSidePanelToggleButton extends StatelessWidget {
  final Map<String, dynamic> evalContext;
  final Color foregroundColor;
  final double size;

  const PlayerSidePanelToggleButton({
    super.key,
    this.evalContext = const {'mediaType': 'video'},
    this.foregroundColor = Colors.white,
    this.size = 20,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: ContributionRegistry.instance,
      builder: (context, _) {
        final slots = ContributionRegistry.instance.extensions
            .resolveSlot('player.sidePanel', evalContext: evalContext);
        if (slots.isEmpty) return const SizedBox.shrink();
        return IconButton(
          icon: Icon(Icons.view_sidebar_outlined, color: foregroundColor, size: size),
          tooltip: '扩展侧栏',
          onPressed: () => PlayerSlotPresentationController.instance.toggleSidePanel(
            context,
            slots: slots,
            readOnlyContext: evalContext,
            compactFallback: (ctx, list, data) => PlayerSidePanelSheet.show(
              ctx,
              slots: list,
              readOnlyContext: data,
            ),
          ),
        );
      },
    );
  }
}

/// 播放器中立 `player.sidePanel` 面板容器（宽屏右侧停靠，窄屏底部抽屉）
class PlayerSidePanelSheet extends StatefulWidget {
  final List<ContributedSlotDescriptor> slots;
  final Map<String, dynamic> readOnlyContext;

  const PlayerSidePanelSheet({
    super.key,
    required this.slots,
    this.readOnlyContext = const {},
  });

  static Future<void> show(
    BuildContext context, {
    required List<ContributedSlotDescriptor> slots,
    Map<String, dynamic> readOnlyContext = const {},
  }) {
    if (slots.isEmpty) return Future.value();
    final isWide = MediaQuery.sizeOf(context).width >= 840;
    if (!isWide) {
      return showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (_) => FractionallySizedBox(
          heightFactor: 0.72,
          child: PlayerSidePanelSheet(
            slots: slots,
            readOnlyContext: readOnlyContext,
          ),
        ),
      );
    }
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '关闭侧栏',
      barrierColor: Colors.black38,
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (dialogCtx, _, __) {
        final theme = Theme.of(dialogCtx);
        final opaqueBg = theme.colorScheme.surface.withOpacity(1.0);
        return Align(
          alignment: Alignment.centerRight,
          child: ClipRRect(
            borderRadius: const BorderRadius.horizontal(left: Radius.circular(16)),
            child: Material(
              elevation: 16,
              color: opaqueBg,
              child: SizedBox(
                width: 390,
                height: double.infinity,
                child: SafeArea(
                  child: PlayerSidePanelSheet(
                    slots: slots,
                    readOnlyContext: readOnlyContext,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  State<PlayerSidePanelSheet> createState() => _PlayerSidePanelSheetState();
}

class _PlayerSidePanelSheetState extends State<PlayerSidePanelSheet> {
  int _activeIndex = 0;

  @override
  Widget build(BuildContext context) {
    final safeIdx = _activeIndex.clamp(0, widget.slots.length - 1);
    final active = widget.slots[safeIdx];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 6),
          child: Row(
            children: [
              Expanded(
                child: widget.slots.length == 1
                    ? Text(
                        active.label.isNotEmpty ? active.label : active.providerId,
                        style: Theme.of(context).textTheme.titleSmall,
                        overflow: TextOverflow.ellipsis,
                      )
                    : SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (var i = 0; i < widget.slots.length; i++) ...[
                              if (i > 0) const SizedBox(width: 6),
                              ChoiceChip(
                                label: Text(widget.slots[i].label.isNotEmpty
                                    ? widget.slots[i].label
                                    : widget.slots[i].providerId),
                                selected: i == safeIdx,
                                onSelected: (_) => setState(() => _activeIndex = i),
                              ),
                            ],
                          ],
                        ),
                      ),
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded, size: 20),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: SlotCarrierHost(
            descriptor: active,
            readOnlyContext: widget.readOnlyContext,
          ),
        ),
      ],
    );
  }
}
