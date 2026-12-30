import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/kernel/contribution_models.dart';
import '../../../core/kernel/contribution_registry.dart';
import '../../../core/kernel/slot_mount_models.dart';
import '../../../core/kernel/web_bundle_permission_store.dart';
import '../../kernel/slot_carrier_host.dart';
import '../../kernel/slot_management_domains.dart';
import '../../kernel/slot_management_page.dart';
import 'audio_background_skin_helpers.dart';

export 'audio_background_skin_helpers.dart';

/// 音频舞台底层背景皮肤插槽宿主（WebView 本体忽略点击；待授权/错误状态通过 `bannerNotifier` 投递至顶层）
class AudioBackgroundSkinHost extends StatelessWidget {
  const AudioBackgroundSkinHost({
    super.key,
    this.onVisualReadyChanged,
    this.bannerNotifier,
  });

  final ValueChanged<bool>? onVisualReadyChanged;
  final ValueNotifier<AudioBackgroundBannerState?>? bannerNotifier;

  void _postBanner(AudioBackgroundBannerState? next) {
    final notifier = bannerNotifier;
    if (notifier == null || notifier.value?.keyId == next?.keyId) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (notifier.value?.keyId != next?.keyId) notifier.value = next;
    });
  }

  void _postReady(bool ready) {
    if (onVisualReadyChanged == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => onVisualReadyChanged?.call(ready));
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: ContributionRegistry.instance,
      builder: (_, __) {
        final active = ContributionRegistry.instance.extensions.resolveActiveAudioBackground();
        if (active == null) {
          _postBanner(null);
          _postReady(false);
          return const SizedBox.shrink();
        }
        return Positioned.fill(
          child: SlotCarrierHost(
            key: ValueKey('audio_bg_skin_${active.uniqueKey}'),
            descriptor: active,
            readOnlyContext: const {'mediaType': 'audio', 'layer': 'background'},
            interactive: false,
            pushSnapshots: true,
            onVisualReadyChanged: (ready) {
              if (ready) _postBanner(null);
              _postReady(ready);
            },
            consentBuilder: (_, pending, decide) {
              _postBanner(AudioBackgroundBannerState(
                keyId: 'consent_${active.uniqueKey}_${pending.join(",")}',
                isError: false,
                title: '「${active.label.isNotEmpty ? active.label : active.providerId}」请求权限',
                body: pending.map((p) => '• ${WebBundlePermissionStore.labelOf(p)} ($p)').join('\n'),
                onDecidePermissions: decide,
              ));
              return const SizedBox.shrink();
            },
            errorBuilder: (_, message) {
              _postBanner(AudioBackgroundBannerState(
                keyId: 'error_${active.uniqueKey}_$message',
                isError: true,
                title: '背景皮肤加载失败',
                body: message,
              ));
              return const SizedBox.shrink();
            },
          ),
        );
      },
    );
  }
}

/// 音频舞台顶栏「背景皮肤」选择器入口按钮
class AudioBackgroundSkinPickerButton extends StatelessWidget {
  const AudioBackgroundSkinPickerButton({super.key});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: ContributionRegistry.instance,
      builder: (context, _) {
        final hasActive =
            ContributionRegistry.instance.extensions.resolveActiveAudioBackground() != null;
        return IconButton(
          key: const Key('audio_stage_bg_skin_btn'),
          tooltip: '背景皮肤',
          icon: Icon(
            Icons.palette_outlined,
            color: hasActive ? Theme.of(context).colorScheme.primary : null,
          ),
          onPressed: () => AudioBackgroundSkinPickerSheet.show(context),
        );
      },
    );
  }
}

/// 通用音频背景皮肤选择器面板（动态枚举已挂载的 `player.background` 插槽）
class AudioBackgroundSkinPickerSheet extends StatelessWidget {
  const AudioBackgroundSkinPickerSheet({super.key, this.onManageSlots});

  final VoidCallback? onManageSlots;

  static Future<void> show(BuildContext context, {VoidCallback? onManageSlots}) {
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => AudioBackgroundSkinPickerSheet(onManageSlots: onManageSlots),
    );
  }

  Future<void> _select(BuildContext context, ContributedSlotDescriptor? desc) async {
    if (desc == null) {
      unawaited(UserSlotMountStore.instance.setActiveAudioBackground(null));
      Navigator.of(context).maybePop();
      return;
    }
    if (desc.carrier == 'webBundle' && desc.permissions.isNotEmpty) {
      final decision = await promptWebBundleConsentDialog(
        context,
        providerId: desc.providerId,
        title: desc.label.isNotEmpty ? desc.label : desc.id,
        declaredPermissions: desc.permissions,
      );
      if (decision == null) return;
    }
    if (!context.mounted) return;
    unawaited(UserSlotMountStore.instance.setActiveAudioBackground(desc.uniqueKey));
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return AnimatedBuilder(
      animation: ContributionRegistry.instance,
      builder: (context, _) {
        final ext = ContributionRegistry.instance.extensions;
        final items = ext.resolveSlot(
          'player.background',
          evalContext: const {'mediaType': 'audio'},
          onlyEnabled: false,
        );
        final activeKey = ext.resolveActiveAudioBackground()?.uniqueKey;

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Text('播放背景皮肤', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                    const Spacer(),
                    TextButton.icon(
                      key: const Key('audio_bg_manage_slots_btn'),
                      onPressed: () {
                        Navigator.of(context).maybePop();
                        if (onManageSlots != null) {
                          onManageSlots!();
                        } else {
                          SlotManagementPage.open(context, initialDomain: SlotManageDomain.audioPlayer);
                        }
                      },
                      icon: const Icon(Icons.extension_outlined, size: 16),
                      label: const Text('管理 / 导入'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: SingleChildScrollView(
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        _SkinOptionCard(
                          key: const ValueKey('audio_bg_option_default'),
                          title: '默认纯净背景',
                          subtitle: '系统主题',
                          selected: activeKey == null,
                          accent: cs.surfaceContainerHighest,
                          onTap: () => _select(context, null),
                        ),
                        for (final desc in items)
                          _SkinOptionCard(
                            key: ValueKey('audio_bg_option_${desc.uniqueKey}'),
                            title: desc.label.isNotEmpty ? desc.label : desc.id,
                            subtitle: desc.carrier == 'webBundle' ? 'WebBundle 前端包' : 'DSL 插槽',
                            selected: activeKey == desc.uniqueKey,
                            accent: cs.primaryContainer,
                            onTap: () => _select(context, desc),
                          ),
                      ],
                    ),
                  ),
                ),
                if (items.isEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    '尚未挂载外部背景皮肤包。可在「插槽管理 → 音频播放器 → 播放背景皮肤」导入基于 WebBundle 的动态背景包（.zip）。',
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.hintColor),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

class _SkinOptionCard extends StatelessWidget {
  const _SkinOptionCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.accent,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      width: 152,
      child: Material(
        color: selected ? cs.primaryContainer.withOpacity(0.55) : accent.withOpacity(0.45),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: selected ? cs.primary : Theme.of(context).dividerColor.withOpacity(0.35),
                width: selected ? 1.8 : 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      selected ? Icons.check_circle_rounded : Icons.layers_outlined,
                      size: 16,
                      color: selected ? cs.primary : cs.onSurfaceVariant,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        subtitle,
                        textAlign: TextAlign.right,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
