import 'package:flutter/material.dart';
import 'package:flutter_spinkit/flutter_spinkit.dart';
import '../../../core/engine/rule_execution_diagnostics.dart';

/// 主页状态视图组件群 (HomeStateViews)
///
/// 专职负责：
/// 1. 加载态骨架与 SpinKit 动画 (HomeLoadingView)；
/// 2. 空白空态与快速引导按钮组 (HomeEmptyView)；
/// 3. 网络与沙箱异常重试视图 (HomeErrorView)。
class HomeStateViews {
  /// 构建加载状态视图
  static Widget buildLoading(BuildContext context, {String message = '正在装配视界数据...'}) {
    final theme = Theme.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SpinKitFadingCircle(
            color: theme.colorScheme.primary,
            size: 42,
          ),
          const SizedBox(height: 16),
          Text(
            message,
            style: TextStyle(fontSize: 13, color: theme.hintColor),
          ),
        ],
      ),
    );
  }

  /// 构建列表后台刷新/切源期间的顶部轻量非阻塞提示条
  static Widget buildRefreshingBanner(BuildContext context, {String message = '加载中...'}) {
    final theme = Theme.of(context);
    return SafeArea(
      bottom: false,
      child: Align(
        alignment: Alignment.topCenter,
        child: Container(
          margin: const EdgeInsets.only(top: 10),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.92),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: theme.colorScheme.primary.withOpacity(0.28)),
            boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 8, offset: Offset(0, 2))],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  valueColor: AlwaysStoppedAnimation(theme.colorScheme.primary),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                message,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: theme.textTheme.bodyMedium?.color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 构建空数据门户视图 (支持根主页与二级子页面/详情语义隔离)
  static Widget buildEmpty(
    BuildContext context, {
    String? ruleTitle,
    bool isSubpage = false,
    VoidCallback? onBack,
    required VoidCallback onRefresh,
    required VoidCallback onOpenMarket,
    required VoidCallback onSwitchRule,
    required VoidCallback onOpenSettings,
  }) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 88,
              height: 88,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  colors: [
                    theme.colorScheme.primary.withOpacity(0.15),
                    theme.colorScheme.secondary.withOpacity(0.1),
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
              ),
              child: Center(
                child: Icon(
                  isSubpage ? Icons.movie_filter_outlined : Icons.explore_outlined,
                  size: 42,
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              isSubpage ? '暂无选集 · 未获取到数据' : '视界辽阔 · 暂无数据',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                letterSpacing: -0.2,
                color: theme.textTheme.titleMedium?.color,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              isSubpage
                  ? '当前条目未解析出有效内容或选集\n您可以尝试重新加载、检查规则，或查看诊断日志'
                  : '当前小程序未返回分类或条目\n您可以切换规则、从市场安装优质规则，或一键从电脑端同步',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                height: 1.5,
                color: theme.hintColor,
              ),
            ),
            const SizedBox(height: 24),
            Wrap(
              spacing: 12,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: isSubpage
                  ? [
                      FilledButton.icon(
                        onPressed: onRefresh,
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        label: const Text('重新加载'),
                      ),
                      TextButton.icon(
                        onPressed: () => RuleExecutionDiagnostics.showSheet(context, ruleTitle: ruleTitle),
                        icon: const Icon(Icons.bug_report_outlined, size: 18),
                        label: const Text('诊断日志'),
                      ),
                      if (onBack != null)
                        OutlinedButton.icon(
                          onPressed: onBack,
                          icon: const Icon(Icons.arrow_back_rounded, size: 18),
                          label: const Text('返回上一级'),
                        ),
                    ]
                  : [
                      FilledButton.icon(
                        onPressed: onRefresh,
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        label: const Text('重新加载'),
                      ),
                      OutlinedButton.icon(
                        onPressed: onOpenMarket,
                        icon: const Icon(Icons.storefront_rounded, size: 18),
                        label: const Text('规则市场'),
                      ),
                      OutlinedButton.icon(
                        onPressed: onSwitchRule,
                        icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                        label: const Text('切换规则'),
                      ),
                      TextButton.icon(
                        onPressed: () => RuleExecutionDiagnostics.showSheet(context, ruleTitle: ruleTitle),
                        icon: const Icon(Icons.bug_report_outlined, size: 18),
                        label: const Text('诊断日志'),
                      ),
                      TextButton.icon(
                        onPressed: onOpenSettings,
                        icon: const Icon(Icons.settings_rounded, size: 18),
                        label: const Text('设置'),
                      ),
                    ],
            ),
          ],
        ),
      ),
    );
  }

  /// 构建异常错误状态视图
  static Widget buildError(
    BuildContext context, {
    String? ruleTitle,
    String? errorMessage,
    required VoidCallback onRetry,
    required VoidCallback onSwitchRule,
  }) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.amber.withOpacity(0.12),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.wifi_off_rounded, size: 36, color: Colors.amber),
            ),
            const SizedBox(height: 16),
            const Text(
              '视界数据获取异常',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              errorMessage ?? '网络连接超时或规则沙箱求值失败',
              textAlign: TextAlign.center,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: theme.hintColor),
            ),
            const SizedBox(height: 20),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('重试'),
                ),
                OutlinedButton(
                  onPressed: onSwitchRule,
                  child: const Text('切换规则'),
                ),
                TextButton.icon(
                  onPressed: () => RuleExecutionDiagnostics.showSheet(context, ruleTitle: ruleTitle),
                  icon: const Icon(Icons.bug_report_outlined, size: 18),
                  label: const Text('诊断日志'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
