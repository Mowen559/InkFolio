import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/config/community_support_links.dart';
import '../../../core/device/device_profile.dart';
import '../../../core/market/tutorial_guide_service.dart';
import '../hiker_embedded_webview.dart';

/// 教程视频外链预览/播放弹窗（支持应用内浏览 B 站等视频页，并提供外部浏览器打开与复制链接）
class TutorialVideoPreviewDialog extends StatelessWidget {
  final TutorialGuideItem item;
  final Future<bool> Function(Uri uri)? launcherOverride;
  final bool embedWebview;

  const TutorialVideoPreviewDialog({
    super.key,
    required this.item,
    this.launcherOverride,
    this.embedWebview = true,
  });

  static Future<void> show(
    BuildContext context,
    TutorialGuideItem item, {
    Future<bool> Function(Uri uri)? launcherOverride,
    bool embedWebview = true,
  }) {
    return showDialog<void>(
      context: context,
      builder: (_) => TutorialVideoPreviewDialog(
        item: item,
        launcherOverride: launcherOverride,
        embedWebview: embedWebview,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isTv = DeviceProfile.isTv(context);
    final size = MediaQuery.sizeOf(context);
    final safe = CommunitySupportLinks.isSafeExternalUrl(item.videoUrl);
    final showWebview = embedWebview && safe && !isTv && size.width >= 340;

    return Dialog(
      insetPadding: EdgeInsets.symmetric(horizontal: isTv ? 40 : 14, vertical: 18),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 840, maxHeight: size.height * 0.86),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.ondemand_video_rounded, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              if (item.summary.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    item.summary,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: theme.hintColor),
                  ),
                ),
              if (showWebview)
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: HikerEmbeddedWebview(
                      url: item.videoUrl,
                      ruleTitle: item.title,
                      showToolbar: true,
                    ),
                  ),
                )
              else
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.5),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('视频来源：${item.platform}', style: const TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      SelectableText(item.videoUrl, style: TextStyle(fontSize: 12, color: theme.colorScheme.primary)),
                    ],
                  ),
                ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  OutlinedButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: item.videoUrl));
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('已复制视频链接')),
                        );
                      }
                    },
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    label: const Text('复制链接'),
                  ),
                  FilledButton.icon(
                    onPressed: safe
                        ? () => CommunitySupportLinks.openExternalLink(
                              context,
                              url: item.videoUrl,
                              label: item.title,
                              launcherOverride: launcherOverride,
                            )
                        : null,
                    icon: const Icon(Icons.open_in_new_rounded, size: 16),
                    label: Text(item.platform == 'BILIBILI' ? '用 B 站 / 浏览器打开' : '外部浏览器打开'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
