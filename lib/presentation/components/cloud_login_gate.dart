import 'package:flutter/material.dart';
import '../../core/auth/cloud_auth_service.dart';
import '../pages/sync/cloud_auth_subpage.dart';

/// 一次登录门禁：
/// 1. 从未登录过且无本地持久化会话 -> 强制拦截至登录/注册页；
/// 2. 已经成功登录过至少一次（且未主动退出） -> 直接进入主界面，不再重复弹出拦截。
class CloudLoginGate extends StatelessWidget {
  final Widget child;
  final bool enabled;

  const CloudLoginGate({
    super.key,
    required this.child,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    final auth = CloudAuthService.instance;
    return AnimatedBuilder(
      animation: auth,
      builder: (context, _) {
        if (!auth.isSessionHydrated) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator(strokeWidth: 2.5)),
          );
        }
        if (auth.canBypassLoginGate) {
          return child;
        }
        return PopScope(
          canPop: false,
          child: Navigator(
            onGenerateRoute: (_) => MaterialPageRoute<void>(
              builder: (_) => const CloudAuthSubpage(asGate: true),
            ),
          ),
        );
      },
    );
  }
}
