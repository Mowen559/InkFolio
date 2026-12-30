import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/kernel/slot_mount_models.dart';
import '../../../core/kernel/web_bundle_permission_store.dart';
import '../../kernel/slot_management_domains.dart';
import '../../kernel/slot_management_page.dart';

/// 音频背景皮肤上层可交互提示状态（错误或待授权），用于在 `SafeArea` 之上独立渲染防遮挡
@immutable
class AudioBackgroundBannerState {
  final String keyId;
  final bool isError;
  final String title;
  final String body;
  final void Function(bool allow)? onDecidePermissions;

  const AudioBackgroundBannerState({
    required this.keyId,
    required this.isError,
    required this.title,
    required this.body,
    this.onDecidePermissions,
  });
}

/// 当音频背景皮肤已成功挂载时，为浅色模式派生高对比深色前景主题（保留用户主色调）
ThemeData buildAudioSkinForegroundTheme(ThemeData base) {
  if (base.brightness == Brightness.dark) return base;
  final scheme = ColorScheme.fromSeed(
    seedColor: base.colorScheme.primary,
    brightness: Brightness.dark,
  );
  return ThemeData(
    useMaterial3: base.useMaterial3,
    colorScheme: scheme,
    brightness: Brightness.dark,
    scaffoldBackgroundColor: const Color(0xFF060914),
    iconTheme: const IconThemeData(color: Colors.white),
  );
}

/// 统一的 WebBundle 敏感权限一键确认弹窗（严格保持 fail-closed 安全契约）
Future<bool?> promptWebBundleConsentDialog(
  BuildContext context, {
  required String providerId,
  required String title,
  required List<String> declaredPermissions,
  bool allowCancel = true,
}) async {
  await WebBundlePermissionStore.instance.ensureLoaded();
  final pending = WebBundlePermissionStore.instance
      .pendingSensitivePermissions(providerId, declaredPermissions);
  if (pending.isEmpty) return true;
  if (!context.mounted) return null;

  final choice = await showDialog<bool>(
    context: context,
    barrierDismissible: allowCancel,
    builder: (dialogCtx) {
      final theme = Theme.of(dialogCtx);
      return AlertDialog(
        title: const Text('扩展权限确认'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('「$title」申请以下权限，授权后将对同一扩展的所有插槽生效：', style: theme.textTheme.bodyMedium),
              const SizedBox(height: 10),
              for (final p in pending)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.shield_outlined, size: 16, color: theme.colorScheme.primary),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '${WebBundlePermissionStore.labelOf(p)} ($p)',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        actions: [
          if (allowCancel)
            TextButton(onPressed: () => Navigator.of(dialogCtx).pop(null), child: const Text('取消')),
          OutlinedButton(onPressed: () => Navigator.of(dialogCtx).pop(false), child: const Text('仅基础权限')),
          FilledButton(onPressed: () => Navigator.of(dialogCtx).pop(true), child: const Text('允许并启用')),
        ],
      );
    },
  );
  if (choice == null) return null;
  await WebBundlePermissionStore.instance.recordDecision(
    providerId: providerId,
    granted: choice ? pending : const [],
    denied: choice ? const [] : pending,
  );
  return choice;
}

/// 顶层悬浮的背景皮肤权限/错误卡片（置于 `SafeArea` 之上且避让透明 `AppBar`）
class AudioBackgroundSkinBannerLayer extends StatelessWidget {
  const AudioBackgroundSkinBannerLayer({super.key, required this.bannerListenable});

  final ValueNotifier<AudioBackgroundBannerState?> bannerListenable;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AudioBackgroundBannerState?>(
      valueListenable: bannerListenable,
      builder: (context, banner, _) {
        if (banner == null) return const SizedBox.shrink();
        final theme = Theme.of(context);
        final cs = theme.colorScheme;
        final topInset = MediaQuery.paddingOf(context).top + kToolbarHeight + 8;
        final accent = banner.isError ? cs.error : cs.primary;
        return Positioned(
          top: topInset,
          left: 16,
          right: 16,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Material(
                key: Key(banner.isError ? 'audio_bg_error_banner' : 'audio_bg_consent_banner'),
                elevation: 10,
                color: cs.surfaceContainerHigh.withOpacity(0.97),
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: accent.withOpacity(0.45)),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            banner.isError ? Icons.broken_image_outlined : Icons.shield_outlined,
                            size: 18,
                            color: accent,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              banner.title,
                              style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(banner.body, style: theme.textTheme.bodySmall?.copyWith(height: 1.45)),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: banner.isError
                            ? [
                                FilledButton.tonal(
                                  key: const Key('audio_bg_reset_default_btn'),
                                  onPressed: () {
                                    bannerListenable.value = null;
                                    unawaited(UserSlotMountStore.instance.setActiveAudioBackground(null));
                                  },
                                  child: const Text('切回默认背景'),
                                ),
                                OutlinedButton(
                                  onPressed: () => SlotManagementPage.open(
                                    context,
                                    initialDomain: SlotManageDomain.audioPlayer,
                                  ),
                                  child: const Text('管理 / 重新导入'),
                                ),
                              ]
                            : [
                                FilledButton(
                                  key: const Key('audio_bg_consent_allow_btn'),
                                  onPressed: () {
                                    final fn = banner.onDecidePermissions;
                                    bannerListenable.value = null;
                                    fn?.call(true);
                                  },
                                  child: const Text('允许并加载'),
                                ),
                                OutlinedButton(
                                  key: const Key('audio_bg_consent_basic_btn'),
                                  onPressed: () {
                                    final fn = banner.onDecidePermissions;
                                    bannerListenable.value = null;
                                    fn?.call(false);
                                  },
                                  child: const Text('仅基础权限'),
                                ),
                              ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
