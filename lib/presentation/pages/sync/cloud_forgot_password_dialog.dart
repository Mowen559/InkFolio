import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/auth/cloud_auth_service.dart';

/// 忘记密码（邮箱验证码重置）弹窗
class CloudForgotPasswordDialog extends StatefulWidget {
  const CloudForgotPasswordDialog({super.key});

  @override
  State<CloudForgotPasswordDialog> createState() => _CloudForgotPasswordDialogState();
}

class _CloudForgotPasswordDialogState extends State<CloudForgotPasswordDialog> {
  final _emailCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();

  bool _sending = false;
  bool _submitting = false;
  int _countdown = 0;
  Timer? _timer;
  String? _error;

  @override
  void dispose() {
    _timer?.cancel();
    _emailCtrl.dispose();
    _codeCtrl.dispose();
    _passwordCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  Future<void> _sendCode() async {
    final email = _emailCtrl.text.trim();
    if (email.isEmpty) {
      setState(() => _error = '请先输入绑定邮箱');
      return;
    }
    setState(() { _sending = true; _error = null; });
    final ok = await CloudAuthService.instance.sendEmailCode(email: email, purpose: 'reset_password');
    if (!mounted) return;
    setState(() => _sending = false);
    if (!ok) {
      setState(() => _error = CloudAuthService.instance.lastError ?? '验证码发送失败');
      return;
    }
    _startCountdown();
  }

  void _startCountdown() {
    _timer?.cancel();
    setState(() => _countdown = 60);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted || _countdown <= 1) {
        t.cancel();
        if (mounted) setState(() => _countdown = 0);
      } else {
        setState(() => _countdown--);
      }
    });
  }

  Future<void> _submit() async {
    final email = _emailCtrl.text.trim();
    final code = _codeCtrl.text.trim();
    final pwd = _passwordCtrl.text.trim();
    if (email.isEmpty || code.length < 6 || pwd.length < 6) {
      setState(() => _error = '请填写完整邮箱、6位验证码和至少6位新密码');
      return;
    }
    if (pwd != _confirmCtrl.text.trim()) {
      setState(() => _error = '两次输入的密码不一致');
      return;
    }
    setState(() { _submitting = true; _error = null; });
    final ok = await CloudAuthService.instance.resetPasswordByEmail(
      email: email,
      code: code,
      newPassword: pwd,
    );
    if (!mounted) return;
    setState(() => _submitting = false);
    if (ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() => _error = CloudAuthService.instance.lastError ?? '重置密码失败');
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('通过邮箱重置密码'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _emailCtrl,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(labelText: '绑定邮箱', border: OutlineInputBorder(), isDense: true),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _codeCtrl,
                    maxLength: 6,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: '邮箱验证码',
                      counterText: '',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: (_sending || _countdown > 0) ? null : _sendCode,
                  child: Text(_countdown > 0 ? '${_countdown}s' : (_sending ? '发送中' : '获取验证码')),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _passwordCtrl,
              obscureText: true,
              decoration: const InputDecoration(labelText: '新密码（至少6位）', border: OutlineInputBorder(), isDense: true),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _confirmCtrl,
              obscureText: true,
              decoration: const InputDecoration(labelText: '确认新密码', border: OutlineInputBorder(), isDense: true),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 12)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _submitting ? null : () => Navigator.of(context).pop(false), child: const Text('取消')),
        FilledButton(onPressed: _submitting ? null : _submit, child: Text(_submitting ? '提交中...' : '确认重置')),
      ],
    );
  }
}
