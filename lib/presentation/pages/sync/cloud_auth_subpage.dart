import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/auth/cloud_auth_service.dart';
import 'cloud_auth_form_widgets.dart';
import 'cloud_forgot_password_dialog.dart';

/// 云端通行证与身份认证设置子页面 (常驻验证码 + 官方节点锁定)
class CloudAuthSubpage extends StatefulWidget {
  const CloudAuthSubpage({super.key});

  @override
  State<CloudAuthSubpage> createState() => _CloudAuthSubpageState();
}

class _CloudAuthSubpageState extends State<CloudAuthSubpage> {
  final _cloudUserCtrl = TextEditingController();
  final _cloudPassCtrl = TextEditingController();
  final _cloudConfirmPassCtrl = TextEditingController();
  final _cloudCaptchaCtrl = TextEditingController();
  final _cloudEmailCtrl = TextEditingController();
  final _cloudEmailCodeCtrl = TextEditingController();

  bool _isCloudSubmitting = false;
  bool _isRegisterMode = false;
  bool _isEmailLoginMode = false;
  bool _obscureCloudPassword = true;
  bool _isCaptchaLoading = false;
  bool _isSendingEmailCode = false;
  int _emailCountdown = 0;
  Timer? _emailTimer;
  CloudCaptchaPayload? _captcha;

  @override
  void initState() {
    super.initState();
    CloudAuthService.instance.addListener(_onAuthUpdate);
    if (!CloudAuthService.instance.isLoggedIn) {
      _refreshCaptcha();
    }
  }

  @override
  void dispose() {
    CloudAuthService.instance.removeListener(_onAuthUpdate);
    _emailTimer?.cancel();
    _cloudUserCtrl.dispose();
    _cloudPassCtrl.dispose();
    _cloudConfirmPassCtrl.dispose();
    _cloudCaptchaCtrl.dispose();
    _cloudEmailCtrl.dispose();
    _cloudEmailCodeCtrl.dispose();
    super.dispose();
  }

  void _onAuthUpdate() {
    if (mounted) setState(() {});
  }

  Future<void> _refreshCaptcha() async {
    if (_isCaptchaLoading) return;
    setState(() => _isCaptchaLoading = true);
    try {
      final payload = await CloudAuthService.instance.fetchCaptcha();
      if (mounted) setState(() => _captcha = payload);
    } finally {
      if (mounted) setState(() => _isCaptchaLoading = false);
    }
  }

  void _showTip(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? Colors.red : Colors.green,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _sendEmailCode(String purpose) async {
    final email = _cloudEmailCtrl.text.trim();
    if (email.isEmpty) {
      _showTip('请先输入邮箱地址', isError: true);
      return;
    }
    setState(() => _isSendingEmailCode = true);
    final ok = await CloudAuthService.instance.sendEmailCode(email: email, purpose: purpose);
    if (!mounted) return;
    setState(() => _isSendingEmailCode = false);
    if (!ok) {
      _showTip(CloudAuthService.instance.lastError ?? '验证码发送失败', isError: true);
      return;
    }
    _showTip('验证码已发送，请查收邮件');
    _emailTimer?.cancel();
    setState(() => _emailCountdown = 60);
    _emailTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted || _emailCountdown <= 1) {
        t.cancel();
        if (mounted) setState(() => _emailCountdown = 0);
      } else {
        setState(() => _emailCountdown--);
      }
    });
  }

  Future<void> _submitCloudAuth(CloudAuthService auth) async {
    if (!_isRegisterMode && _isEmailLoginMode) {
      final email = _cloudEmailCtrl.text.trim();
      final code = _cloudEmailCodeCtrl.text.trim();
      if (email.isEmpty || code.length < 6) {
        _showTip('请输入绑定邮箱和 6 位验证码', isError: true);
        return;
      }
      setState(() => _isCloudSubmitting = true);
      final ok = await auth.loginByEmail(email: email, code: code);
      if (!mounted) return;
      setState(() => _isCloudSubmitting = false);
      if (ok) {
        _showTip('登录成功');
        _cloudEmailCodeCtrl.clear();
      } else {
        _showTip(auth.lastError ?? '邮箱验证码登录失败', isError: true);
      }
      return;
    }

    final u = _cloudUserCtrl.text.trim();
    final p = _cloudPassCtrl.text.trim();
    final c = _cloudCaptchaCtrl.text.trim();
    final email = _cloudEmailCtrl.text.trim();
    final emailCode = _cloudEmailCodeCtrl.text.trim();

    if (u.isEmpty || p.isEmpty) {
      _showTip('请输入云端账号和密码', isError: true);
      return;
    }
    if (_isRegisterMode && p != _cloudConfirmPassCtrl.text.trim()) {
      _showTip('两次输入的密码不一致', isError: true);
      return;
    }
    if (_isRegisterMode && email.isNotEmpty && emailCode.length < 6) {
      _showTip('填写注册邮箱时请输入 6 位邮箱验证码', isError: true);
      return;
    }
    if (!_isRegisterMode && (_captcha?.enabled ?? false) && c.isEmpty) {
      _showTip('请输入验证码', isError: true);
      return;
    }

    setState(() => _isCloudSubmitting = true);
    final success = _isRegisterMode
        ? await auth.register(username: u, password: p, email: email, emailCode: emailCode)
        : await auth.login(
            username: u,
            password: p,
            captchaId: _captcha?.captchaId,
            captchaCode: c,
          );

    if (!mounted) return;
    setState(() => _isCloudSubmitting = false);

    if (success) {
      if (_isRegisterMode) {
        _showTip('注册成功，请使用新账号登录');
      } else {
        final syncTip = auth.lastWebDavSyncStatus;
        _showTip(syncTip != null && syncTip.isNotEmpty ? '登录成功 · $syncTip' : '登录成功');
      }
      _cloudPassCtrl.clear();
      _cloudConfirmPassCtrl.clear();
      _cloudCaptchaCtrl.clear();
      _cloudEmailCodeCtrl.clear();
      if (_isRegisterMode) setState(() => _isRegisterMode = false);
    } else {
      _showTip(auth.lastError ?? '认证失败，请稍后重试', isError: true);
      _cloudCaptchaCtrl.clear();
      _refreshCaptcha();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final auth = CloudAuthService.instance;

    return Scaffold(
      appBar: AppBar(title: const Text('云端通行证与身份认证')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540),
            child: Card(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: auth.isLoggedIn
                    ? CloudAuthLoggedInView(auth: auth, onLoggedOut: _refreshCaptcha)
                    : _buildLoginForm(theme, auth),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEmailCodeInput(String purpose) {
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: _cloudEmailCodeCtrl,
            maxLength: 6,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: '邮箱验证码',
              counterText: '',
              border: OutlineInputBorder(),
              prefixIcon: Icon(Icons.mark_email_read_outlined),
              isDense: true,
            ),
          ),
        ),
        const SizedBox(width: 8),
        OutlinedButton(
          onPressed: (_isSendingEmailCode || _emailCountdown > 0) ? null : () => _sendEmailCode(purpose),
          child: Text(_emailCountdown > 0 ? '${_emailCountdown}s' : (_isSendingEmailCode ? '发送中' : '获取验证码')),
        ),
      ],
    );
  }

  Widget _buildLoginForm(ThemeData theme, CloudAuthService auth) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.cloud_outlined, color: theme.colorScheme.primary, size: 24),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _isRegisterMode ? '注册 DeepCloud 云端通行证' : '登录 DeepCloud 云端通行证',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        if (!_isRegisterMode) ...[
          const SizedBox(height: 12),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('密码登录'), icon: Icon(Icons.key_outlined, size: 16)),
              ButtonSegment(value: true, label: Text('邮箱验证码'), icon: Icon(Icons.mail_outline, size: 16)),
            ],
            selected: {_isEmailLoginMode},
            onSelectionChanged: (val) => setState(() => _isEmailLoginMode = val.first),
          ),
        ],
        const SizedBox(height: 14),
        if (!_isRegisterMode && _isEmailLoginMode) ...[
          TextField(
            controller: _cloudEmailCtrl,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(
              labelText: '绑定邮箱',
              border: OutlineInputBorder(),
              prefixIcon: Icon(Icons.email_outlined),
              isDense: true,
            ),
          ),
          const SizedBox(height: 12),
          _buildEmailCodeInput('login'),
        ] else ...[
          TextField(
            controller: _cloudUserCtrl,
            decoration: const InputDecoration(
              labelText: '用户名',
              border: OutlineInputBorder(),
              prefixIcon: Icon(Icons.person_outline),
              isDense: true,
            ),
          ),
          if (_isRegisterMode) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _cloudEmailCtrl,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(
                labelText: '安全邮箱（用于邮箱登录/找回密码）',
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.email_outlined),
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            _buildEmailCodeInput('register'),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: _cloudPassCtrl,
            obscureText: _obscureCloudPassword,
            decoration: InputDecoration(
              labelText: '密码',
              border: const OutlineInputBorder(),
              prefixIcon: const Icon(Icons.lock_outline),
              isDense: true,
              suffixIcon: IconButton(
                icon: Icon(_obscureCloudPassword ? Icons.visibility_off : Icons.visibility, size: 18),
                onPressed: () => setState(() => _obscureCloudPassword = !_obscureCloudPassword),
              ),
            ),
          ),
          if (_isRegisterMode) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _cloudConfirmPassCtrl,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: '确认密码',
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.lock_reset),
                isDense: true,
              ),
            ),
          ] else ...[
            const SizedBox(height: 12),
            CloudCaptchaField(
              controller: _cloudCaptchaCtrl,
              captcha: _captcha,
              isLoading: _isCaptchaLoading,
              onRefresh: _refreshCaptcha,
            ),
          ],
        ],
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            icon: _isCloudSubmitting
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : Icon(_isRegisterMode ? Icons.person_add : Icons.login),
            label: Text(_isRegisterMode ? '立即注册' : '登录通行证'),
            onPressed: _isCloudSubmitting ? null : () => _submitCloudAuth(auth),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            if (!_isRegisterMode)
              TextButton(
                onPressed: () async {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (_) => const CloudForgotPasswordDialog(),
                  );
                  if (ok == true) _showTip('密码已重置，请使用新密码登录');
                },
                child: const Text('忘记密码？', style: TextStyle(fontSize: 13)),
              )
            else
              const SizedBox.shrink(),
            TextButton(
              onPressed: () {
                setState(() => _isRegisterMode = !_isRegisterMode);
                _cloudCaptchaCtrl.clear();
                _refreshCaptcha();
              },
              child: Text(
                _isRegisterMode ? '已有账号？去登录' : '没有账号？立即注册',
                style: const TextStyle(fontSize: 13),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
