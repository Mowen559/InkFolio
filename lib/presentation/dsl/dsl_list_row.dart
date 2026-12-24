import 'package:flutter/material.dart';
import '../../core/toolkits/runtime_env_installer_service.dart';
import '../../core/toolkits/runtime_env_models.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../components/tv_focusable_card.dart';
import '../theme/deep_ui_tokens.dart';
import 'dsl_icon_or_image.dart';

typedef DslListRowActionCallback = void Function(
  List<Map<String, dynamic>> actions, {
  Map<String, dynamic>? item,
  int? index,
  Map<String, dynamic>? event,
});

class DslListRow extends StatelessWidget {
  final DeepNodeDefinition node;
  final Map<String, dynamic> props;
  final Map<String, dynamic>? item;
  final int? index;
  final DslListRowActionCallback onTrigger;

  const DslListRow({
    super.key,
    required this.node,
    required this.props,
    this.item,
    this.index,
    required this.onTrigger,
  });

  static Color _badgeTint(String? name, DeepUiTokens tokens, ColorScheme scheme) {
    switch (name) {
      case 'amber':
        return scheme.tertiary.withOpacity(0.16);
      case 'emerald':
      case 'teal':
        return scheme.secondary.withOpacity(0.16);
      case 'rose':
        return scheme.error.withOpacity(0.14);
      case 'blue':
      case 'cyan':
      case 'purple':
      default:
        return tokens.accentSoft;
    }
  }

  static Color _badgeInk(String? name, DeepUiTokens tokens, ColorScheme scheme) {
    switch (name) {
      case 'amber':
        return scheme.tertiary;
      case 'emerald':
      case 'teal':
        return scheme.secondary;
      case 'rose':
        return scheme.error;
      case 'blue':
      case 'cyan':
      case 'purple':
      default:
        return tokens.accent;
    }
  }

  static IconData _rowIcon(String? key) {
    switch (key) {
      case 'palette':
        return Icons.palette_rounded;
      case 'home':
        return Icons.home_rounded;
      case 'widgets':
        return Icons.grid_view_rounded;
      case 'search':
        return Icons.search_rounded;
      case 'play':
        return Icons.play_arrow_rounded;
      case 'badge':
        return Icons.verified_rounded;
      case 'account':
        return Icons.person_rounded;
      case 'tv':
        return Icons.tv_rounded;
      case 'link':
        return Icons.link_rounded;
      case 'network':
        return Icons.lan_rounded;
      case 'qrcode':
        return Icons.qr_code_2_rounded;
      case 'key':
        return Icons.key_rounded;
      case 'logout':
        return Icons.logout_rounded;
      case 'source':
        return Icons.source_rounded;
      case 'code':
        return Icons.code_rounded;
      case 'shield':
        return Icons.verified_user_rounded;
      case 'settings':
        return Icons.settings_rounded;
      case 'terminal':
        return Icons.terminal_rounded;
      case 'delete':
      case 'trash':
        return Icons.delete_outline_rounded;
      case 'check':
        return Icons.check_circle_outline_rounded;
      case 'warning':
        return Icons.warning_amber_rounded;
      case 'swap':
        return Icons.swap_horiz_rounded;
      case 'download':
        return Icons.cloud_download_rounded;
      case 'refresh':
        return Icons.refresh_rounded;
      case 'bolt':
        return Icons.bolt_rounded;
      case 'cube':
        return Icons.inventory_2_rounded;
      case 'copy':
        return Icons.content_copy_rounded;
      case 'radar':
        return Icons.track_changes_rounded;
      case 'server':
        return Icons.dns_rounded;
      case 'nas':
        return Icons.storage_rounded;
      case 'layers':
        return Icons.layers_rounded;
      case 'live':
        return Icons.sensors_rounded;
      case 'file':
        return Icons.insert_drive_file_rounded;
      case 'folder':
        return Icons.folder_rounded;
      case 'zip':
        return Icons.folder_zip_rounded;
      case 'cloud':
        return Icons.cloud_queue_rounded;
      default:
        return Icons.tune_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final progressKey = '${props['progressKey'] ?? ''}'.trim();
    if (progressKey.isEmpty) return _buildRowContent(context, null);
    return ValueListenableBuilder<RuntimeDownloadProgress?>(
      valueListenable: RuntimeEnvInstallerService.progressNotifier,
      builder: (ctx, prog, _) => _buildRowContent(
          ctx, (prog != null && prog.runtimeId == progressKey) ? prog : null),
    );
  }

  Widget _buildRowContent(BuildContext context, RuntimeDownloadProgress? prog) {
    final theme = Theme.of(context);
    final tokens = DeepUiTokens.of(context);
    final trailing = '${props['trailing'] ?? ''}'.trim();
    final rawSub = '${props['subtitle'] ?? ''}'.trim();
    final pct = prog?.percent;
    final subMb = prog != null
        ? (prog.totalBytes > 0
            ? '${prog.phase} · ${(prog.receivedBytes / (1024 * 1024)).toStringAsFixed(1)} / ${(prog.totalBytes / (1024 * 1024)).toStringAsFixed(1)} MB'
            : '${prog.phase} · ${(prog.receivedBytes / (1024 * 1024)).toStringAsFixed(1)} MB')
        : rawSub;
    return LayoutBuilder(builder: (ctx, box) {
      final narrow = box.maxWidth < 330;
      final iconSz = narrow ? 26.0 : 30.0;
      return TvFocusable(
        scaleMultiplier: 1.0,
        borderRadius: BorderRadius.circular(10),
        showFocusBorder: true,
        showFocusShadow: true,
        focusBorderColor: theme.colorScheme.primary,
        onTap: (prog != null || node.onClick.isEmpty)
            ? null
            : () => onTrigger(node.onClick, item: item, index: index),
        builder: (_, focused) => Container(
          color: focused
              ? theme.dividerColor.withOpacity(0.45)
              : Colors.transparent,
          padding: EdgeInsets.symmetric(
              horizontal: narrow ? 11 : 16, vertical: narrow ? 10 : 13),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  if (DslIconOrImage.isImageSource(props['icon']?.toString()))
                    DslIconOrImage(
                      rawIcon: props['icon']?.toString(),
                      fallbackIcon: _rowIcon(props['icon']?.toString()),
                      size: iconSz,
                      borderRadius: BorderRadius.circular(8),
                    )
                  else
                    Container(
                      width: iconSz,
                      height: iconSz,
                      decoration: BoxDecoration(
                        color: _badgeTint(
                          props['iconColor']?.toString(),
                          tokens,
                          theme.colorScheme,
                        ),
                        borderRadius: BorderRadius.circular(9),
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        _rowIcon(props['icon']?.toString()),
                        size: narrow ? 15 : 17,
                        color: _badgeInk(
                          props['iconColor']?.toString(),
                          tokens,
                          theme.colorScheme,
                        ),
                      ),
                    ),
                  SizedBox(width: narrow ? 10 : 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${props['title'] ?? ''}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: narrow ? 13.5 : 14,
                                fontWeight: FontWeight.w600,
                                color: theme.colorScheme.onSurface)),
                        if (subMb.isNotEmpty)
                          Text(subMb,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 11.5,
                                  color: prog != null
                                      ? theme.colorScheme.primary
                                      : theme.hintColor)),
                      ],
                    ),
                  ),
                  if (prog != null) ...[
                    const SizedBox(width: 8),
                    SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                            value: prog.ratio, strokeWidth: 2)),
                    const SizedBox(width: 6),
                    Text(pct != null ? '$pct%' : '进行中',
                        style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: theme.colorScheme.primary)),
                  ] else ...[
                    if (trailing.isNotEmpty) ...[
                      SizedBox(width: narrow ? 6 : 8),
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: narrow ? 72 : 96),
                        child: Text(trailing,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.right,
                            style: TextStyle(
                                fontSize: narrow ? 11.5 : 12.5,
                                color: theme.hintColor)),
                      ),
                      const SizedBox(width: 2),
                    ],
                    Icon(Icons.chevron_right_rounded,
                        size: narrow ? 16 : 18, color: theme.hintColor),
                    if (node.onRemove.isNotEmpty)
                      IconButton(
                        tooltip: '${props['removeLabel'] ?? '移除记录'}',
                        visualDensity: VisualDensity.compact,
                        icon: Icon(Icons.close_rounded,
                            size: 18, color: theme.hintColor),
                        onPressed: () =>
                            onTrigger(node.onRemove, item: item, index: index),
                      ),
                  ],
                ],
              ),
              if (prog != null) ...[
                const SizedBox(height: 8),
                ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                        value: prog.ratio, minHeight: 3.5)),
              ],
            ],
          ),
        ),
      );
    });
  }
}
