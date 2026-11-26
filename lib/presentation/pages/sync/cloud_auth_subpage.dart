import 'package:flutter/material.dart';
import '../../../core/auth/cloud_auth_service.dart';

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

  bool _isCloudSubmitting = false;
  bool _isRegisterMode = false;
  bool _obscureCloudPassword = true;
  bool _isCaptchaLoading = false;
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
    _cloudUserCtrl.dispose();
    _cloudPassCtrl.dispose();
    _cloudConfirmPassCtrl.dispose();
    _cloudCaptchaCtrl.dispose();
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

  Future<void> _submitCloudAuth(CloudAuthService auth) async {
    final u = _cloudUserCtrl.text.trim();
    final p = _cloudPassCtrl.text.trim();
    final c = _cloudCaptchaCtrl.text.trim();

    if (u.isEmpty || p.isEmpty) {
      _showTip('请输入云端账号和密码', isError: true);
      return;
    }
    if (_isRegisterMode && p != _cloudConfirmPassCtrl.text.trim()) {
      _showTip('两次输入的密码不一致', isError: true);
      return;
    }
    if (c.isEmpty) {
      _showTip('请输入验证码', isError: true);
      return;
    }

    setState(() => _isCloudSubmitting = true);
    final success = _isRegisterMode
        ? await auth.register(username: u, password: p)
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
                    ? _buildLoggedInView(theme, auth)
                    : _buildLoginForm(theme, auth),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLoggedInView(ThemeData theme, CloudAuthService auth) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            CircleAvatar(
              backgroundColor: theme.colorScheme.primaryContainer,
              child: Icon(Icons.person_rounded, color: theme.colorScheme.primary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    auth.username ?? '已登录用户',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  const Text(
                    '官方服务中枢: 已连接',
                    style: TextStyle(fontSize: 12, color: Colors.green),
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.green.withOpacity(0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Text(
                '已连接',
                style: TextStyle(fontSize: 11, color: Colors.green, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            icon: const Icon(Icons.logout_rounded, size: 18),
            label: const Text('退出登录'),
            style: OutlinedButton.styleFrom(
              foregroundColor: theme.colorScheme.error,
              side: BorderSide(color: theme.colorScheme.error.withOpacity(0.5)),
            ),
            onPressed: () async {
              await auth.logout();
              _refreshCaptcha();
            },
          ),
        ),
      ],
    );
  }

  Widget _buildCaptchaField(ThemeData theme) {
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: _cloudCaptchaCtrl,
            maxLength: 6,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(
              labelText: '验证码',
              hintText: '请输入4位验证码',
              counterText: '',
              border: OutlineInputBorder(),
              prefixIcon: Icon(Icons.verified_user_outlined),
              isDense: true,
            ),
          ),
        ),
        const SizedBox(width: 10),
        InkWell(
          onTap: _isCaptchaLoading ? null : _refreshCaptcha,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            height: 48,
            width: 110,
            decoration: BoxDecoration(
              border: Border.all(color: theme.dividerColor),
              borderRadius: BorderRadius.circular(8),
              color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.3),
            ),
            alignment: Alignment.center,
            child: _isCaptchaLoading
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : (_captcha?.imageBytes != null
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: Image.memory(
                          _captcha!.imageBytes!,
                          height: 42,
                          width: 104,
                          fit: BoxFit.contain,
                        ),
                      )
                    : Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.refresh, size: 16, color: theme.colorScheme.primary),
                          const SizedBox(width: 4),
                          Text('换一张', style: TextStyle(fontSize: 12, color: theme.colorScheme.primary)),
                        ],
                      )),
          ),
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
        const SizedBox(height: 16),
        TextField(
          controller: _cloudUserCtrl,
          decoration: const InputDecoration(
            labelText: '用户名 / 邮箱',
            border: OutlineInputBorder(),
            prefixIcon: Icon(Icons.person_outline),
            isDense: true,
          ),
        ),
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
              icon: Icon(
                _obscureCloudPassword ? Icons.visibility_off : Icons.visibility,
                size: 18,
              ),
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
        ],
        const SizedBox(height: 12),
        _buildCaptchaField(theme),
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
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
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
        ),
      ],
    );
  }
}
