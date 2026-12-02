import 'dart:async';
import 'package:flutter/material.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import '../../database/app_database.dart';
import '../../engine/hiker_isolate_runner.dart';
import '../../engine/isolate/isolate_warm_pool.dart';
import '../../player/media_url_expiry_guard.dart';

/// 脚本动作与视频解析期间的安全加载遮罩控制器
///
/// 职责：
/// 1. 持续覆盖整个 `@lazyRule` 求值、媒体嗅探、切线刷新全流程，不因固定短超时提前消失；
/// 2. 通过精确 `ModalRoute` 引用关闭弹窗，避免在目标页（如 `PlayerPage`）刚 push 后误关上层页面或泄漏遮罩。
class ActionLoadingOverlay {
  ActionLoadingOverlay({
    this.maxDuration = const Duration(seconds: 45),
  });

  final Duration maxDuration;
  BuildContext? _dialogCtx;
  Route<dynamic>? _dialogRoute;
  Timer? _watchdog;
  bool _closed = false;

  bool get isShowing => !_closed && _dialogRoute != null;

  void show(BuildContext context, {String? message}) {
    if (_closed || !context.mounted) return;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black26,
      builder: (ctx) {
        if (_closed) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            final route = ModalRoute.of(ctx);
            if (ctx.mounted && route != null && route.isActive) {
              Navigator.of(ctx).removeRoute(route);
            }
          });
          return const SizedBox.shrink();
        }
        _dialogCtx = ctx;
        _dialogRoute = ModalRoute.of(ctx);
        return PopScope(
          canPop: false,
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 18),
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.74),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(
                    width: 34,
                    height: 34,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.8,
                      color: Colors.white,
                    ),
                  ),
                  if (message != null && message.trim().isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      message.trim(),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
    _watchdog = Timer(maxDuration, close);
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _watchdog?.cancel();
    _watchdog = null;
    final ctx = _dialogCtx;
    final route = _dialogRoute;
    _dialogCtx = null;
    _dialogRoute = null;
    if (ctx == null || !ctx.mounted || route == null || !route.isActive) return;
    try {
      final nav = Navigator.of(ctx);
      if (route.isCurrent) {
        nav.pop();
      } else {
        nav.removeRoute(route);
      }
    } catch (_) {}
  }

  /// 若脚本产出单条已过期短效签名直链，自动清理规则缓存并无感重跑一次
  static Future<List<RuleItem>> refreshIfExpiredSingleMedia({
    required List<RuleItem> jsResult,
    required HikerRule rule,
    required String code,
    required String currentUrl,
    required String inputVal,
    int? myIndex,
    String? currentHtml,
    required Map<String, dynamic> pageParams,
    List<RuleItem>? currentItems,
  }) async {
    if (jsResult.length != 1) return jsResult;
    final candidateUrl = (jsResult.first.url ?? '').trim();
    if (candidateUrl.isEmpty || !MediaUrlExpiryGuard.isLikelyExpired(candidateUrl)) {
      return jsResult;
    }
    await AppDatabase.instance.clearRulePlayCachesForUrl(rule.title, [candidateUrl]);
    HikerIsolateWarmPool.instance.invalidateRule(rule.title);
    final freshEngine = HikerIsolateRunner(rule: rule, timeout: const Duration(seconds: 30));
    try {
      await freshEngine.initSandbox(
        currentUrl: currentUrl,
        page: 1,
        input: inputVal,
        myIndex: myIndex,
        initialHtml: currentHtml,
        initialPageParams: pageParams,
        initialItems: currentItems,
        prefetchUrl: false,
      );
      final retried = await freshEngine.executeCode('js:$code', fromAction: true);
      return retried.isNotEmpty ? retried : jsResult;
    } finally {
      freshEngine.dispose();
    }
  }
}
