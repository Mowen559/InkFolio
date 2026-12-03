import 'package:flutter/material.dart';
import '../../../core/rules/secret_space_service.dart';

/// 秘密空间密钥设置、解锁、锁定与重置弹窗
class SecretSpaceDialog extends StatefulWidget {
  const SecretSpaceDialog({super.key});

  static Future<void> show(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (_) => const SecretSpaceDialog(),
    );
  }

  @override
  State<SecretSpaceDialog> createState() => _SecretSpaceDialogState();
}

class _SecretSpaceDialogState extends State<SecretSpaceDialog> {
  final _pinController = TextEditingController();
  String? _errorText;

  @override
  void dispose() {
    _pinController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final svc = SecretSpaceService.instance;
    final pin = _pinController.text.trim();
    if (!svc.hasPasscode) {
      final ok = await svc.setupPasscode(pin);
      if (!ok) {
        setState(() => _errorText = '请输入至少 4 位密码');
        return;
      }
      if (mounted) Navigator.of(context).pop();
      return;
    }
    if (svc.isLocked) {
      final ok = await svc.unlock(pin);
      if (!ok) {
        setState(() => _errorText = '密码错误，请重试');
        return;
      }
      if (mounted) Navigator.of(context).pop();
      return;
    }
    svc.lock();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final svc = SecretSpaceService.instance;
    final configured = svc.hasPasscode;
    final locked = svc.isLocked;

    return AlertDialog(
      title: const Text('秘密空间管理'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            !configured
                ? '设置至少 4 位密码，锁定后将自动隐藏秘密空间内的规则。'
                : locked
                    ? '输入密码以解锁秘密空间规则。'
                    : '秘密空间当前处于解锁状态，可随时锁定或清除。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (!configured || locked) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _pinController,
              obscureText: true,
              decoration: InputDecoration(
                labelText: configured ? '输入密码' : '设置密码（至少 4 位）',
                errorText: _errorText,
                border: const OutlineInputBorder(),
                isDense: true,
              ),
              onSubmitted: (_) => _submit(),
            ),
          ],
        ],
      ),
      actions: [
        if (configured)
          TextButton(
            onPressed: () async {
              await svc.clearSecretSpace();
              if (context.mounted) Navigator.of(context).pop();
            },
            child: const Text('重置清除'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(!configured ? '启用' : (locked ? '解锁' : '立即锁定')),
        ),
      ],
    );
  }
}
