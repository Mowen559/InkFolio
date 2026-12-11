import 'dart:async';
import 'package:flutter/material.dart';

Future<bool>? _activePairingDialogFuture;

/// 手机端弹出局域网协同配对确认对话框（防重入 + 视觉强化）
Future<bool> showLanPairingConfirmDialog(
  BuildContext? context, {
  required String clientName,
  required String clientIp,
}) {
  if (context == null || !context.mounted) return Future.value(false);
  final existing = _activePairingDialogFuture;
  if (existing != null) return existing;

  final future = showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      final cs = theme.colorScheme;
      final displayClient = clientName.trim().isNotEmpty ? clientName.trim() : '未知桌面设备';
      final displayIp = clientIp.trim().isNotEmpty ? clientIp.trim() : '同局域网设备';
      return AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        titlePadding: const EdgeInsets.fromLTRB(22, 20, 22, 8),
        contentPadding: const EdgeInsets.fromLTRB(22, 8, 22, 16),
        actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
        title: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: cs.primary.withOpacity(0.12),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(Icons.devices_other_rounded, color: cs.primary, size: 21),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Text(
                '局域网协同配对请求',
                style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest.withOpacity(0.45),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: theme.dividerColor.withOpacity(0.6)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    displayClient,
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: cs.onSurface),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '来源地址：$displayIp',
                    style: TextStyle(fontSize: 12, color: theme.hintColor),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '对方请求通过局域网协同调用本机的 TVBox JAR / .so 解析能力。\n允许后将自动下发安全令牌；仅建议对您本人可控的局域网设备授权。',
              style: TextStyle(fontSize: 12.8, height: 1.48, color: theme.hintColor),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('拒绝'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.of(ctx).pop(true),
            icon: const Icon(Icons.verified_user_rounded, size: 17),
            label: const Text('允许配对'),
          ),
        ],
      );
    },
  ).then((v) => v == true);

  _activePairingDialogFuture = future;
  return future.whenComplete(() {
    if (identical(_activePairingDialogFuture, future)) {
      _activePairingDialogFuture = null;
    }
  });
}
