import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import '../../../core/auth/cloud_auth_service.dart';
import '../../../core/auth/cloud_github_oauth_service.dart';
import 'cloud_github_browser_auth_dialog.dart';

/// 通行证登录页内的「使用 GitHub 登录」按钮（含内置授权页与已有邮箱安全绑定弹窗）
class CloudGitHubLoginButton extends StatefulWidget {
  final bool disabled;
  final ValueChanged<String> onSuccess;
  final ValueChanged<String> onError;

  const CloudGitHubLoginButton({
    super.key,
    this.disabled = false,
    required this.onSuccess,
    required this.onError,
  });

  @override
  State<CloudGitHubLoginButton> createState() => _CloudGitHubLoginButtonState();
}

class _CloudGitHubLoginButtonState extends State<CloudGitHubLoginButton> {
  bool _busy = false;

  Future<void> _startLogin() async {
    if (_busy || widget.disabled) return;
    setState(() => _busy = true);
    final auth = CloudAuthService.instance;
    final dio = Dio(BaseOptions(connectTimeout: const Duration(seconds: 12), receiveTimeout: const Duration(seconds: 30)));
    try {
      final pkce = CloudGitHubOAuthService.generatePkcePair();
      final nonce = CloudGitHubOAuthService.generateNonce();
      final issued = await CloudGitHubOAuthService.requestAuthUrl(
        dio: dio,
        serverBaseUrl: auth.serverBaseUrl,
        nonce: nonce,
        codeChallenge: pkce.challenge,
      );
      if (!mounted) return;
      final cb = await launchGitHubAuthorizationFlow(
        context,
        dio: dio,
        serverBaseUrl: auth.serverBaseUrl,
        authorizationUrl: issued.authorizationUrl,
        state: issued.state,
        codeChallenge: pkce.challenge,
      );
      if (!mounted || cb == null) return;
      if (cb.hasError) {
        widget.onError(cb.errorDescription?.isNotEmpty == true ? cb.errorDescription! : '已取消 GitHub 授权');
        return;
      }
      if (!cb.hasCode) {
        widget.onError('未收到有效的 GitHub 授权码');
        return;
      }
      final res = await CloudGitHubOAuthService.exchangeCallback(
        auth: auth,
        dio: dio,
        code: cb.code!,
        state: cb.state!,
        codeVerifier: pkce.verifier,
      );
      if (!mounted) return;
      if (res.status == GitHubLoginStatus.success) {
        widget.onSuccess('GitHub 登录成功');
      } else if (res.status == GitHubLoginStatus.bindingRequired && res.bindingTicket != null) {
        await _showBindDialog(auth, dio, res.bindingTicket!);
      } else {
        widget.onError(res.message ?? 'GitHub 登录失败');
      }
    } catch (e) {
      if (mounted) widget.onError('GitHub 登录失败：${e.toString().replaceFirst("Exception: ", "")}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showBindDialog(CloudAuthService auth, Dio dio, String ticket) async {
    final emailCtrl = TextEditingController();
    final codeCtrl = TextEditingController();
    var countdown = 0;
    Timer? timer;
    String? errorMsg;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('验证并绑定已有账号', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('该 GitHub 邮箱已关联现有墨海账号，请验证邮箱验证码完成安全绑定。', style: TextStyle(fontSize: 12.5)),
                const SizedBox(height: 12),
                TextField(
                  controller: emailCtrl,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(labelText: '绑定邮箱', isDense: true, border: OutlineInputBorder()),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: codeCtrl,
                        maxLength: 6,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: '6 位验证码',
                          counterText: '',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: countdown > 0
                          ? null
                          : () async {
                              try {
                                await CloudGitHubOAuthService.sendBindingEmailCode(
                                  dio: dio,
                                  serverBaseUrl: auth.serverBaseUrl,
                                  ticket: ticket,
                                );
                                setDlg(() {
                                  countdown = 60;
                                  errorMsg = null;
                                });
                                timer?.cancel();
                                timer = Timer.periodic(const Duration(seconds: 1), (t) {
                                  if (!ctx.mounted || countdown <= 1) {
                                    t.cancel();
                                    if (ctx.mounted) setDlg(() => countdown = 0);
                                  } else {
                                    setDlg(() => countdown--);
                                  }
                                });
                              } catch (_) {
                                if (ctx.mounted) setDlg(() => errorMsg = '发送验证码失败，请稍后重试');
                              }
                            },
                      child: Text(countdown > 0 ? '${countdown}s' : '获取验证码'),
                    ),
                  ],
                ),
                if (errorMsg != null) ...[
                  const SizedBox(height: 8),
                  Text(errorMsg!, style: TextStyle(fontSize: 12, color: Theme.of(ctx).colorScheme.error)),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
              onPressed: () async {
                final res = await CloudGitHubOAuthService.confirmBinding(
                  auth: auth,
                  dio: dio,
                  ticket: ticket,
                  email: emailCtrl.text,
                  code: codeCtrl.text,
                );
                if (!ctx.mounted) return;
                if (res.status == GitHubLoginStatus.success) {
                  Navigator.pop(ctx);
                  widget.onSuccess('GitHub 账号绑定并登录成功');
                } else {
                  setDlg(() => errorMsg = res.message ?? '绑定失败');
                }
              },
              child: const Text('确认绑定并登录'),
            ),
          ],
        ),
      ),
    );
    timer?.cancel();
    emailCtrl.dispose();
    codeCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final enabled = !_busy && !widget.disabled;
    final iconColor = theme.colorScheme.onSurface.withOpacity(enabled ? 0.88 : 0.38);
    return Center(
      child: Tooltip(
        message: _busy ? '正在授权 GitHub...' : '使用 GitHub 登录',
        child: Material(
          color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.45),
          shape: CircleBorder(side: BorderSide(color: theme.dividerColor.withOpacity(0.45))),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const ValueKey('cloud_auth_github_login_btn'),
            onTap: enabled ? _startLogin : null,
            customBorder: const CircleBorder(),
            child: SizedBox(
              width: 44,
              height: 44,
              child: Center(
                child: _busy
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : CustomPaint(
                        size: const Size(24, 24),
                        painter: GitHubLogoPainter(color: iconColor),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 轻量矢量 GitHub 官方 Octocat 图标（无额外图片/SVG 依赖）
class GitHubLogoPainter extends CustomPainter {
  final Color color;
  const GitHubLogoPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / 24.0;
    canvas.save();
    canvas.scale(scale, scale);
    final path = Path()
      ..moveTo(12, 0.5)
      ..cubicTo(5.37, 0.5, 0, 5.87, 0, 12.5)
      ..cubicTo(0, 17.8, 3.44, 22.3, 8.21, 23.89)
      ..cubicTo(8.81, 24, 9.03, 23.63, 9.03, 23.31)
      ..cubicTo(9.03, 23.02, 9.02, 22.07, 9.01, 21.05)
      ..cubicTo(6, 21.6, 5.22, 20.31, 4.98, 19.63)
      ..cubicTo(4.84, 19.28, 4.26, 18.21, 3.75, 17.92)
      ..cubicTo(3.33, 17.69, 2.73, 17.14, 3.74, 17.12)
      ..cubicTo(4.69, 17.1, 5.37, 17.99, 5.6, 18.36)
      ..cubicTo(6.68, 20.19, 8.42, 19.68, 9.11, 19.36)
      ..cubicTo(9.22, 18.58, 9.53, 18.05, 9.88, 17.75)
      ..cubicTo(7.21, 17.45, 4.42, 16.42, 4.42, 11.83)
      ..cubicTo(4.42, 10.52, 4.89, 9.45, 5.66, 8.61)
      ..cubicTo(5.54, 8.31, 5.12, 7.08, 5.78, 5.42)
      ..cubicTo(5.78, 5.42, 6.79, 5.1, 9.08, 6.65)
      ..cubicTo(10.04, 6.38, 11.06, 6.25, 12.08, 6.25)
      ..cubicTo(13.1, 6.25, 14.12, 6.38, 15.08, 6.65)
      ..cubicTo(17.37, 5.09, 18.38, 5.42, 18.38, 5.42)
      ..cubicTo(19.04, 7.08, 18.62, 8.31, 18.5, 8.61)
      ..cubicTo(19.27, 9.45, 19.74, 10.51, 19.74, 11.83)
      ..cubicTo(19.74, 16.43, 16.94, 17.45, 14.27, 17.75)
      ..cubicTo(14.7, 18.12, 15.08, 18.84, 15.08, 19.96)
      ..cubicTo(15.08, 21.56, 15.06, 22.84, 15.06, 23.31)
      ..cubicTo(15.06, 23.63, 15.28, 24.01, 15.89, 23.89)
      ..cubicTo(20.66, 22.3, 24.08, 17.8, 24.08, 12.5)
      ..cubicTo(24.08, 5.87, 18.7, 0.5, 12, 0.5)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant GitHubLogoPainter oldDelegate) => oldDelegate.color != color;
}
