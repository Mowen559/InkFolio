import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../theme/deep_ui_tokens.dart';
import 'quark_browser_models.dart';

/// 夸克风浏览器嗅探到的媒体资源列表弹窗（点击顶栏/底栏媒体数量徽章打开）。
Future<void> showQuarkDetectedMediaSheet(
  BuildContext context, {
  required List<QuarkDetectedMedia> items,
  required ValueChanged<QuarkDetectedMedia> onPlay,
  required VoidCallback onClear,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) {
      final t = DeepUiTokens.of(ctx);
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.radar_rounded, size: 18, color: t.accent),
                  const SizedBox(width: 6),
                  Text(
                    '嗅探到 ${items.length} 个媒体资源',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: t.textPrimary),
                  ),
                  const Spacer(),
                  if (items.isNotEmpty)
                    TextButton(
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        onClear();
                      },
                      child: const Text('清空'),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              if (items.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  child: Center(
                    child: Text('暂未检测到音视频流，播放网页视频后会自动捕获', style: TextStyle(fontSize: 13, color: t.textSecondary)),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.52),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: items.length,
                    separatorBuilder: (_, __) => Divider(height: 1, color: t.borderSubtle),
                    itemBuilder: (_, i) {
                      final m = items[i];
                      return ListTile(
                        dense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                        leading: Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: t.accentSoft,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            m.isAudio ? Icons.audiotrack_rounded : Icons.play_circle_outline_rounded,
                            size: 20,
                            color: t.accent,
                          ),
                        ),
                        title: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                              margin: const EdgeInsets.only(right: 6),
                              decoration: BoxDecoration(
                                color: t.accentSoft,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                m.formatTag,
                                style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: t.accent),
                              ),
                            ),
                            Expanded(
                              child: Text(m.displayLabel, maxLines: 1, overflow: TextOverflow.ellipsis),
                            ),
                          ],
                        ),
                        subtitle: Text(
                          m.host.isNotEmpty ? '${m.host} · ${m.url}' : m.url,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, color: t.textSecondary),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: '复制直链',
                              icon: const Icon(Icons.copy_rounded, size: 17),
                              onPressed: () {
                                Clipboard.setData(ClipboardData(text: m.url));
                                ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                                  const SnackBar(content: Text('已复制媒体直链')),
                                );
                              },
                            ),
                            FilledButton.tonal(
                              style: FilledButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(horizontal: 10),
                              ),
                              onPressed: () {
                                Navigator.of(ctx).pop();
                                onPlay(m);
                              },
                              child: const Text('播放', style: TextStyle(fontSize: 12)),
                            ),
                          ],
                        ),
                        onTap: () {
                          Navigator.of(ctx).pop();
                          onPlay(m);
                        },
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}
