import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/auth/oidc_self_service.dart';

/// 展示一次性的 OIDC 客户端凭据（Client ID 与仅显示一次的 Client Secret）
Future<void> showOidcSecretDialog(BuildContext context, OidcClientSecretInfo secret) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(secret.clientSecret != null ? '保存客户端密钥' : '公共客户端已创建'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              secret.clientSecret != null
                  ? '密钥仅本次显示，关闭后无法再次读取；丢失时只能轮换。'
                  : '公共客户端不使用密钥，授权时必须携带 PKCE。',
              style: TextStyle(fontSize: 12.5, color: Theme.of(ctx).hintColor),
            ),
            const SizedBox(height: 14),
            _CredentialCopyBox(label: 'Client ID', value: secret.clientId),
            if (secret.clientSecret != null) ...[
              const SizedBox(height: 10),
              _CredentialCopyBox(label: 'Client Secret', value: secret.clientSecret!),
            ],
          ],
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('我已保存'),
        ),
      ],
    ),
  );
}

/// 申请或编辑单点登录（OIDC）应用弹窗；创建成功时返回 OidcClientSecretInfo，编辑成功返回 true
Future<Object?> showOidcClientEditorDialog(
  BuildContext context, {
  OidcClientInfo? existing,
}) {
  return showDialog<Object?>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _OidcClientEditorDialog(existing: existing),
  );
}

class _CredentialCopyBox extends StatelessWidget {
  final String label;
  final String value;

  const _CredentialCopyBox({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: theme.hintColor)),
        const SizedBox(height: 4),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.45),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: theme.dividerColor.withOpacity(0.5)),
          ),
          child: Row(
            children: [
              Expanded(
                child: SelectableText(
                  value,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.copy_rounded, size: 17),
                tooltip: '复制 $label',
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: value));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已复制 $label')));
                  }
                },
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _OidcClientEditorDialog extends StatefulWidget {
  final OidcClientInfo? existing;

  const _OidcClientEditorDialog({this.existing});

  @override
  State<_OidcClientEditorDialog> createState() => _OidcClientEditorDialogState();
}

class _OidcClientEditorDialogState extends State<_OidcClientEditorDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _prefixCtrl;
  late final TextEditingController _redirectsCtrl;
  late final TextEditingController _logoutRedirectsCtrl;
  late final TextEditingController _scopesCtrl;
  late String _clientType;
  late bool _requireConsent;
  bool _submitting = false;
  String? _errorText;

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameCtrl = TextEditingController(text: e?.clientName ?? '');
    _prefixCtrl = TextEditingController(text: 'deepcloud-app');
    _redirectsCtrl = TextEditingController(
      text: e != null && e.redirectUris.isNotEmpty
          ? e.redirectUris.join('\n')
          : 'deepcloud://miniapp/auth/callback',
    );
    _logoutRedirectsCtrl = TextEditingController(
      text: e != null ? e.postLogoutRedirectUris.join('\n') : '',
    );
    _scopesCtrl = TextEditingController(
      text: e != null && e.scopes.isNotEmpty ? e.scopes.join(' ') : 'openid profile email',
    );
    _clientType = e?.clientType ?? 'PUBLIC';
    _requireConsent = e?.requireConsent ?? true;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _prefixCtrl.dispose();
    _redirectsCtrl.dispose();
    _logoutRedirectsCtrl.dispose();
    _scopesCtrl.dispose();
    super.dispose();
  }

  List<String> _splitLines(String raw) =>
      raw.split(RegExp(r'\r?\n')).map((e) => e.trim()).where((e) => e.isNotEmpty).toSet().toList();

  List<String> _splitTokens(String raw) =>
      raw.split(RegExp(r'[\s,]+')).map((e) => e.trim()).where((e) => e.isNotEmpty).toSet().toList();

  Future<void> _submit() async {
    final name = _nameCtrl.text.trim();
    final prefix = _prefixCtrl.text.trim().toLowerCase();
    final redirects = _splitLines(_redirectsCtrl.text);
    final logoutRedirects = _splitLines(_logoutRedirectsCtrl.text);
    final scopes = _splitTokens(_scopesCtrl.text);

    if (name.isEmpty) {
      setState(() => _errorText = '请输入应用名称');
      return;
    }
    if (!_isEdit && !RegExp(r'^[a-z0-9][a-z0-9-]{1,30}$').hasMatch(prefix)) {
      setState(() => _errorText = 'ID 前缀需为 2-31 位字母、数字或连字符，且以字母或数字开头');
      return;
    }
    if (redirects.isEmpty) {
      setState(() => _errorText = '至少填写一个回调地址');
      return;
    }
    if (!scopes.contains('openid')) {
      setState(() => _errorText = 'Scopes 必须包含 openid');
      return;
    }

    setState(() {
      _submitting = true;
      _errorText = null;
    });
    try {
      if (_isEdit) {
        await OidcSelfService.instance.updateMyClient(
          widget.existing!.clientId,
          clientName: name,
          redirectUris: redirects,
          postLogoutRedirectUris: logoutRedirects,
          scopes: scopes,
          requireConsent: _requireConsent,
        );
        if (mounted) Navigator.of(context).pop(true);
      } else {
        final secret = await OidcSelfService.instance.createMyClient(
          clientName: name,
          clientIdPrefix: prefix,
          clientType: _clientType,
          redirectUris: redirects,
          postLogoutRedirectUris: logoutRedirects,
          scopes: scopes,
          requireConsent: _requireConsent,
        );
        if (mounted) Navigator.of(context).pop(secret);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _errorText = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(_isEdit ? '编辑单点登录应用' : '申请单点登录应用'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '强制授权码模式与 PKCE。回调地址支持 HTTPS、deepcloud:// 及本地回环 HTTP。',
                style: TextStyle(fontSize: 12, color: theme.hintColor),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _nameCtrl,
                decoration: const InputDecoration(labelText: '应用名称 *', border: OutlineInputBorder(), isDense: true),
              ),
              if (!_isEdit) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _prefixCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Client ID 前缀 *',
                    hintText: '例如 miniapp-demo',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: _clientType,
                  decoration: const InputDecoration(labelText: '客户端类型', border: OutlineInputBorder(), isDense: true),
                  items: const [
                    DropdownMenuItem(value: 'PUBLIC', child: Text('公共客户端（无密钥，适合纯前端/小程序）')),
                    DropdownMenuItem(value: 'CONFIDENTIAL', child: Text('机密客户端（有密钥，适合有后端服务）')),
                  ],
                  onChanged: (v) => setState(() => _clientType = v ?? 'PUBLIC'),
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                controller: _redirectsCtrl,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: '回调地址 Redirect URIs *（每行一个）',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _logoutRedirectsCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: '登出回调地址（可选，每行一个）',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _scopesCtrl,
                decoration: const InputDecoration(
                  labelText: 'Scopes *（空格分隔，须包含 openid）',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('需要用户授权确认', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500)),
                subtitle: Text(
                  '关闭后，已登录墨海的用户进入小程序时将直接静默完成单点登录',
                  style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                ),
                value: _requireConsent,
                onChanged: (v) => setState(() => _requireConsent = v),
              ),
              if (_errorText != null) ...[
                const SizedBox(height: 6),
                Text(_errorText!, style: TextStyle(fontSize: 12.5, color: theme.colorScheme.error)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _submitting ? null : _submit,
          child: _submitting
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('保存'),
        ),
      ],
    );
  }
}
