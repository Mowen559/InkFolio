import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/auth/cloud_auth_service.dart';
import '../../../core/auth/cloud_invite_quota_service.dart';
import '../../../core/device/device_profile.dart';
import 'cloud_auth_form_widgets.dart';
import 'cloud_bind_email_dialog.dart';
import 'cloud_forgot_password_dialog.dart';
import 'cloud_github_login_button.dart';
import 'cloud_qr_login_panel.dart';

/// 云端通行证与身份认证设置子页面 (支持设置页跳转与启动门禁模式)
class CloudAuthSubpage extends StatefulWidget {
  final bool asGate;
  const CloudAuthSubpage({super.key, this.asGate = false});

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
  final _cloudInviteCodeCtrl = TextEditingController();

  bool _isCloudSubmitting = false;
  bool _isRegisterMode = false;
  String _loginMethod = 'password';
  bool _qrDefaultApplied = false;
  bool _obscureCloudPassword = true;
  bool _isCaptchaLoading = false;
  bool _isSendingEmailCode = false;
  int _emailCountdown = 0;
  Timer? _emailTimer;
  CloudCaptchaPayload? _captcha;
  RegisterConfigInfo? _registerConfig;

  @override
  void initState() {
    super.initState();
    CloudAuthService.instance.addListener(_onAuthUpdate);
    if (!CloudAuthService.instance.isLoggedIn) {
      _refreshCaptcha();
      CloudInviteQuotaService.instance.fetchRegisterConfig().then((cfg) {
        if (mounted && cfg != null) setState(() => _registerConfig = cfg);
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_qrDefaultApplied) {
      _qrDefaultApplied = true;
      if (DeviceProfile.isTv(context)) {
        _loginMethod = 'qr';
      }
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
    _cloudEmailCtrl.dispose(); _cloudEmailCodeCtrl.dispose(); _cloudInviteCodeCtrl.dispose();
    super.dispose();
  }

  void _onAuthUpdate() { if (mounted) setState(() {}); }
  void _handleLoggedOut() {
    _refreshCaptcha();
    CloudInviteQuotaService.instance.fetchRegisterConfig().then((cfg) {
      if (mounted && cfg != null) setState(() => _registerConfig = cfg);
    });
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
    if (!_isRegisterMode && _loginMethod == 'email') {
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
    final inviteCode = _cloudInviteCodeCtrl.text.trim();

    if (_isRegisterMode && _registerConfig?.registerMode == 'CLOSED') {
      _showTip('当前平台暂未开放新用户注册', isError: true);
      return;
    }
    if (_isRegisterMode && _registerConfig?.registerMode == 'INVITE_REQUIRED' && inviteCode.isEmpty) {
      _showTip('当前注册需填写有效的邀请码', isError: true);
      return;
    }
    if (u.isEmpty || p.isEmpty) { _showTip('请输入云端账号和密码', isError: true); return; }
    if (_isRegisterMode && p != _cloudConfirmPassCtrl.text.trim()) { _showTip('两次输入的密码不一致', isError: true); return; }
    if (_isRegisterMode && (_registerConfig?.emailAuthRequired ?? false) && email.isEmpty) {
      _showTip('当前已开启邮箱认证，请填写安全邮箱并完成验证', isError: true); return;
    }
    if (_isRegisterMode && email.isNotEmpty && emailCode.length < 6) {
      _showTip('填写注册邮箱时请输入 6 位邮箱验证码', isError: true); return;
    }
    if (!_isRegisterMode && (_captcha?.enabled ?? false) && c.isEmpty) { _showTip('请输入验证码', isError: true); return; }

    setState(() => _isCloudSubmitting = true);
    final success = _isRegisterMode
        ? await auth.register(
            username: u,
            password: p,
            email: email,
            emailCode: emailCode,
            inviteCode: inviteCode,
          )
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
    } else if (!_isRegisterMode && auth.pendingEmailBindTicket != null) {
      if (await CloudBindEmailDialog.showGuided(context, auth.pendingEmailBindTicket!) && mounted) {
        _cloudPassCtrl.clear(); _cloudCaptchaCtrl.clear();
        _showTip('安全邮箱绑定成功，已登录');
      }
    } else {
      _showTip(auth.lastError ?? '认证失败，请稍后重试', isError: true);
      _cloudCaptchaCtrl.clear(); _refreshCaptcha();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final auth = CloudAuthService.instance;

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !widget.asGate,
        title: Text(widget.asGate ? '登录墨海云笈' : '云端通行证与身份认证'),
      ),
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
                    ? CloudAuthLoggedInView(auth: auth, onLoggedOut: _handleLoggedOut)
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
    final isTv = DeviceProfile.isTv(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.cloud_outlined, color: theme.colorScheme.primary, size: 24),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                _isRegisterMode ? '注册 DeepCloud 云端通行证' : '登录 DeepCloud 云端通行证',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
        if (!_isRegisterMode) ...[
          const SizedBox(height: 12),
          Center(
            child: SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'qr', label: Text('扫码'), icon: Icon(Icons.qr_code_2, size: 16)),
                ButtonSegment(value: 'password', label: Text('密码'), icon: Icon(Icons.key_outlined, size: 16)),
                ButtonSegment(value: 'email', label: Text('邮箱'), icon: Icon(Icons.mail_outline, size: 16)),
              ],
              selected: {_loginMethod},
              onSelectionChanged: (val) => setState(() => _loginMethod = val.first),
            ),
          ),
        ],
        const SizedBox(height: 14),
        if (!_isRegisterMode && _loginMethod == 'qr') ...[
          Center(
            child: CloudQrLoginPanel(
              isTv: isTv,
              onSuccess: () => _showTip('扫码登录成功'),
              onError: (msg) => _showTip(msg, isError: true),
            ),
          ),
          const SizedBox(height: 8),
        ] else if (!_isRegisterMode && _loginMethod == 'email') ...[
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
              decoration: InputDecoration(
                labelText: (_registerConfig?.emailAuthRequired ?? false)
                    ? '安全邮箱 *（用于邮箱登录/找回密码）'
                    : '安全邮箱（用于邮箱登录/找回密码）',
                border: const OutlineInputBorder(),
                prefixIcon: const Icon(Icons.email_outlined),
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
            const SizedBox(height: 12),
            if (_registerConfig?.registerMode == 'CLOSED')
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.errorContainer.withOpacity(0.5),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '平台当前已关闭新用户注册，请联系管理员开通账号。',
                  style: TextStyle(fontSize: 12.5, color: theme.colorScheme.onErrorContainer),
                ),
              )
            else ...[
              TextField(
                controller: _cloudInviteCodeCtrl,
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(
                  labelText: _registerConfig?.registerMode == 'INVITE_REQUIRED' ? '邀请码 *' : '邀请码（选填）',
                  hintText: _registerConfig?.registerMode == 'INVITE_REQUIRED'
                      ? '请输入有效邀请码'
                      : '有管理员邀请码可填写，获赠规则云空间额度',
                  border: const OutlineInputBorder(),
                  prefixIcon: const Icon(Icons.confirmation_number_outlined),
                  isDense: true,
                ),
              ),
              if (_registerConfig?.defaultStorageEnabled == true) ...[
                const SizedBox(height: 6),
                Text(
                  '当前新用户登录默认赠送 ${(_registerConfig!.defaultStorageBytes / (1024 * 1024)).toStringAsFixed(1)} MB 规则云空间',
                  style: TextStyle(fontSize: 11.5, color: theme.colorScheme.primary),
                ),
              ],
            ],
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
        if (_isRegisterMode || _loginMethod != 'qr') ...[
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
              onPressed: (_isCloudSubmitting || (_isRegisterMode && _registerConfig?.registerMode == 'CLOSED'))
                  ? null
                  : () => _submitCloudAuth(auth),
            ),
          ),
          if (!_isRegisterMode) ...[
            const SizedBox(height: 10),
            CloudGitHubLoginButton(
              disabled: _isCloudSubmitting,
              onSuccess: (msg) => _showTip(msg),
              onError: (msg) => _showTip(msg, isError: true),
            ),
          ],
        ],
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
        if (widget.asGate)
          CloudAuthOfflineGateFooter(
            submitting: _isCloudSubmitting,
            onEnterOffline: () => auth.enterOfflineGuestMode(),
          ),
      ],
    );
  }
}
