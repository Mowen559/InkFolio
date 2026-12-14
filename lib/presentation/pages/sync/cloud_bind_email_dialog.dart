import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/auth/cloud_auth_service.dart';

/// 邮箱绑定 / 换绑与登录后置引导绑定弹窗
class CloudBindEmailDialog extends StatefulWidget {
  final String? bindTicket;
  final String? currentEmail;

  const CloudBindEmailDialog({super.key, this.bindTicket, this.currentEmail});

  static Future<bool> showGuided(BuildContext context, String bindTicket) async =>
      (await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => CloudBindEmailDialog(bindTicket: bindTicket),
      )) == true;

  @override
  State<CloudBindEmailDialog> createState() => _CloudBindEmailDialogState();
}

/// 已登录个人中心绑定/换绑邮箱入口卡片
class CloudBindEmailActionTile extends StatelessWidget {
  final String? currentEmail;
  const CloudBindEmailActionTile({super.key, this.currentEmail});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasEmail = currentEmail?.isNotEmpty ?? false;
    return Material(
      color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.35),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: theme.dividerColor.withOpacity(0.35)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () async {
          final ok = await showDialog<bool>(
            context: context,
            builder: (_) => CloudBindEmailDialog(currentEmail: currentEmail),
          );
          if (ok == true && context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('安全邮箱已更新')));
          }
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Icon(Icons.mark_email_read_outlined, size: 19, color: theme.colorScheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(hasEmail ? '更换绑定邮箱' : '绑定安全邮箱',
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                    Text(
                      hasEmail ? '当前：$currentEmail（一邮一号，支持随时换绑）' : '绑定后支持邮箱验证码登录、找回密码与通知接收',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, size: 18, color: theme.hintColor),
            ],
          ),
        ),
      ),
    );
  }
}

class _CloudBindEmailDialogState extends State<CloudBindEmailDialog> {
  final _emailCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  bool _sending = false;
  bool _submitting = false;
  int _countdown = 0;
  Timer? _timer;
  String? _error;

  bool get _isGuided => widget.bindTicket != null && widget.bindTicket!.isNotEmpty;
  bool get _isRebind => !_isGuided && (widget.currentEmail?.trim().isNotEmpty ?? false);

  @override
  void dispose() {
    _timer?.cancel();
    _emailCtrl.dispose();
    _codeCtrl.dispose();
    super.dispose();
  }

  String? _validateTargetEmail(String email) {
    if (email.isEmpty) return '请先输入目标邮箱地址';
    final cur = widget.currentEmail?.trim().toLowerCase();
    if (!_isGuided && cur != null && cur.isNotEmpty && cur == email.toLowerCase()) {
      return '该邮箱已绑定到当前账号，请输入新的邮箱地址';
    }
    return null;
  }

  Future<void> _sendCode() async {
    final email = _emailCtrl.text.trim();
    final err = _validateTargetEmail(email);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    setState(() { _sending = true; _error = null; });
    final ok = await CloudAuthService.instance.sendEmailCode(email: email, purpose: 'bind_email');
    if (!mounted) return;
    setState(() => _sending = false);
    if (!ok) {
      setState(() => _error = CloudAuthService.instance.lastError ?? '验证码发送失败');
      return;
    }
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
    final err = _validateTargetEmail(email);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    if (code.length < 6) {
      setState(() => _error = '请输入 6 位邮箱验证码');
      return;
    }
    setState(() { _submitting = true; _error = null; });
    final auth = CloudAuthService.instance;
    final ok = _isGuided
        ? await auth.completeGuidedEmailBind(bindTicket: widget.bindTicket!, email: email, code: code)
        : await auth.bindAccountEmail(email: email, code: code);
    if (!mounted) return;
    setState(() => _submitting = false);
    if (ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() => _error = auth.lastError ?? '邮箱绑定失败');
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = _isGuided ? '需先绑定安全邮箱' : (_isRebind ? '更换绑定邮箱' : '绑定安全邮箱');
    return AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _isGuided
                  ? '管理员已开启强制邮箱认证，请先完成唯一邮箱验证绑定后继续登录。'
                  : (_isRebind
                      ? '当前已绑：${widget.currentEmail}（一邮一号，请输入新邮箱完成换绑）'
                      : '绑定安全邮箱后可用于邮箱登录、通知接收与找回密码。'),
              style: TextStyle(fontSize: 12.5, color: Theme.of(context).hintColor),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _emailCtrl,
              keyboardType: TextInputType.emailAddress,
              decoration: InputDecoration(
                labelText: _isRebind ? '新邮箱地址' : '安全邮箱',
                border: const OutlineInputBorder(),
                isDense: true,
              ),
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
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: const TextStyle(fontSize: 12, color: Colors.red)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _submitting ? null : _submit,
          child: Text(_submitting ? '提交中...' : (_isGuided ? '完成绑定并登录' : '确认提交')),
        ),
      ],
    );
  }
}
