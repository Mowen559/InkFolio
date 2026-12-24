import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import '../../../core/auth/cloud_auth_email_helper.dart';
import '../../../core/auth/cloud_auth_service.dart';
import '../../../core/auth/cloud_github_oauth_service.dart';
import 'cloud_github_browser_auth_dialog.dart';
import 'cloud_github_login_button.dart';

/// 已登录个人中心内的「GitHub 账号」绑定状态、主动绑定与安全解绑卡片
class CloudGitHubBindingTile extends StatefulWidget {
  final CloudAuthService auth;
  final Future<List<SocialBindingInfo>> Function()? loadBindings;
  final Future<SocialBindingInfo?> Function()? bindHandler;
  final Future<void> Function()? unbindHandler;

  const CloudGitHubBindingTile({
    super.key,
    required this.auth,
    this.loadBindings,
    this.bindHandler,
    this.unbindHandler,
  });

  @override
  State<CloudGitHubBindingTile> createState() => _CloudGitHubBindingTileState();
}

class _CloudGitHubBindingTileState extends State<CloudGitHubBindingTile> {
  SocialBindingInfo? _github;
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      final list = await (widget.loadBindings?.call() ??
          CloudGitHubOAuthService.fetchSocialBindings(auth: widget.auth));
      if (!mounted) return;
      SocialBindingInfo? matched;
      for (final item in list) {
        if (item.provider.toLowerCase() == 'github') {
          matched = item;
          break;
        }
      }
      setState(() { _github = matched; _loading = false; });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = CloudAuthEmailHelper.extractErrorMessage(
          e,
          serverBaseUrl: widget.auth.serverBaseUrl,
          fallback: '暂无法获取绑定状态',
        );
      });
    }
  }

  Future<void> _handleBind() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      SocialBindingInfo? bound;
      if (widget.bindHandler != null) {
        bound = await widget.bindHandler!();
      } else {
        final dio = Dio(BaseOptions(connectTimeout: const Duration(seconds: 12), receiveTimeout: const Duration(seconds: 30)));
        final pkce = CloudGitHubOAuthService.generatePkcePair();
        final nonce = CloudGitHubOAuthService.generateNonce();
        final issued = await CloudGitHubOAuthService.requestAuthUrl(
          dio: dio,
          serverBaseUrl: widget.auth.serverBaseUrl,
          nonce: nonce,
          codeChallenge: pkce.challenge,
        );
        if (!mounted) return;
        final cb = await launchGitHubAuthorizationFlow(
          context,
          dio: dio,
          serverBaseUrl: widget.auth.serverBaseUrl,
          authorizationUrl: issued.authorizationUrl,
          state: issued.state,
          codeChallenge: pkce.challenge,
        );
        if (!mounted || cb == null) return;
        if (cb.hasError) {
          _showToast(cb.errorDescription?.isNotEmpty == true ? cb.errorDescription! : '已取消 GitHub 授权');
          return;
        }
        if (!cb.hasCode) {
          _showToast('未收到有效的 GitHub 授权码');
          return;
        }
        bound = await CloudGitHubOAuthService.bindSocialAccount(
          auth: widget.auth,
          provider: 'github',
          code: cb.code!,
          state: cb.state!,
          codeVerifier: pkce.verifier,
        );
      }
      if (!mounted || bound == null) return;
      setState(() { _github = bound; _error = null; });
      _showToast('GitHub 账号已绑定');
    } catch (e) {
      if (mounted) {
        _showToast(CloudAuthEmailHelper.extractErrorMessage(
          e,
          serverBaseUrl: widget.auth.serverBaseUrl,
          fallback: '绑定失败，请稍后重试',
        ));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleUnbind() async {
    if (_busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('解绑 GitHub 账号', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        content: const Text('解绑后将无法使用该 GitHub 账号快捷登录当前墨海通行证。是否继续？', style: TextStyle(fontSize: 13)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认解绑'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await (widget.unbindHandler?.call() ??
          CloudGitHubOAuthService.unbindSocialProvider(auth: widget.auth, provider: 'github'));
      if (!mounted) return;
      setState(() => _github = null);
      _showToast('已解绑 GitHub 账号');
    } catch (e) {
      if (mounted) {
        _showToast(CloudAuthEmailHelper.extractErrorMessage(
          e,
          serverBaseUrl: widget.auth.serverBaseUrl,
          fallback: '解绑失败，请稍后重试',
        ));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showToast(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isBound = _github != null;
    final email = _github?.email?.trim() ?? '';
    final subtitle = _loading
        ? '正在查询绑定状态...'
        : _error != null
            ? _error!
            : isBound
                ? (email.isNotEmpty ? '已绑定 · $email' : '已绑定')
                : '未绑定 · 绑定后可用 GitHub 快捷登录';

    return Material(
      color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.35),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: theme.dividerColor.withOpacity(0.35)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            SizedBox(
              width: 19,
              height: 19,
              child: CustomPaint(painter: GitHubLogoPainter(color: theme.colorScheme.primary)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('GitHub 账号', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: _error != null ? theme.colorScheme.error : theme.hintColor,
                    ),
                  ),
                ],
              ),
            ),
            if (_loading || _busy)
              const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
            else if (_error != null)
              TextButton(
                key: const ValueKey('github_binding_retry_btn'),
                onPressed: _refresh,
                child: const Text('重试'),
              )
            else if (isBound)
              TextButton(
                key: const ValueKey('github_binding_unbind_btn'),
                style: TextButton.styleFrom(foregroundColor: theme.colorScheme.error),
                onPressed: _handleUnbind,
                child: const Text('解绑'),
              )
            else
              TextButton(
                key: const ValueKey('github_binding_bind_btn'),
                onPressed: _handleBind,
                child: const Text('去绑定'),
              ),
          ],
        ),
      ),
    );
  }
}
