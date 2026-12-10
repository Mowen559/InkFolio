import 'package:flutter/material.dart';

Future<bool> showDslCapabilityDialog(BuildContext context, String app, String capability, String resource) async {
  if (!context.mounted) return false;
  return await showDialog<bool>(context: context, builder: (dialogContext) => AlertDialog(
    title: const Text('应用能力授权'),
    content: Text('应用：${app.split('@').first}\n请求能力：$capability\n范围：$resource'),
    actions: [
      TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('拒绝')),
      FilledButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('允许')),
    ],
  )) ?? false;
}
