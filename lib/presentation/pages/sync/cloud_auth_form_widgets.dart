import 'package:flutter/material.dart';
import '../../../core/auth/cloud_auth_service.dart';

/// 云端通行证已登录卡片视图
class CloudAuthLoggedInView extends StatelessWidget {
  final CloudAuthService auth;
  final VoidCallback onLoggedOut;

  const CloudAuthLoggedInView({super.key, required this.auth, required this.onLoggedOut});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
                  Text(auth.username ?? '已登录用户',
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const Text('官方服务中枢: 已连接', style: TextStyle(fontSize: 12, color: Colors.green)),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.green.withOpacity(0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Text('已连接',
                  style: TextStyle(fontSize: 11, color: Colors.green, fontWeight: FontWeight.bold)),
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
              onLoggedOut();
            },
          ),
        ),
      ],
    );
  }
}

/// 图形验证码输入组件
class CloudCaptchaField extends StatelessWidget {
  final TextEditingController controller;
  final CloudCaptchaPayload? captcha;
  final bool isLoading;
  final VoidCallback onRefresh;

  const CloudCaptchaField({
    super.key,
    required this.controller,
    required this.captcha,
    required this.isLoading,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: controller,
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
          onTap: isLoading ? null : onRefresh,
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
            child: isLoading
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : (captcha?.imageBytes != null
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: Image.memory(captcha!.imageBytes!, height: 42, width: 104, fit: BoxFit.contain),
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
}
