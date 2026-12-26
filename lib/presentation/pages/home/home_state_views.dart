import 'package:flutter/material.dart';
import 'package:skeletonizer/skeletonizer.dart';
import '../../../core/device/deep_breakpoints.dart';
import '../../../core/engine/rule_execution_diagnostics.dart';
import '../../theme/deep_ui_tokens.dart';

/// 主页状态视图组件群 (HomeStateViews)
///
/// 专职负责：
/// 1. 自适应多列海报骨架加载态 (Skeletonizer)；
/// 2. 精装卡片空态与快速引导按钮组；
/// 3. 网络与沙箱异常重试视图。
class HomeStateViews {
  /// 构建电影级自适应海报网格骨架加载视图
  static Widget buildLoading(BuildContext context, {String message = '正在装配视界数据...'}) {
    final tokens = DeepUiTokens.of(context);
    return LayoutBuilder(
      builder: (ctx, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(ctx).width;
        final cols = DeepBreakpoints.resolveGridColumns(
          availableWidth: width,
          columns: const {'mobile': 3, 'desktop': 5, 'tv': 6},
        );
        final pad = DeepBreakpoints.isCompactWidth(width) ? 12.0 : 20.0;
        final itemCount = cols * 2;
        return Skeletonizer(
          enabled: true,
          child: SingleChildScrollView(
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(pad, 14, pad, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (var i = 0; i < 5; i++)
                      Container(
                        width: 64 + (i % 2) * 18.0,
                        height: 28,
                        decoration: BoxDecoration(
                          color: tokens.surfaceSubtle,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cols,
                    mainAxisSpacing: 14,
                    crossAxisSpacing: 12,
                    childAspectRatio: 0.58,
                  ),
                  itemCount: itemCount,
                  itemBuilder: (_, __) => Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Container(
                          decoration: BoxDecoration(
                            color: tokens.surfaceSubtle,
                            borderRadius: BorderRadius.circular(tokens.radiusCard),
                            border: Border.all(color: tokens.borderSubtle, width: 0.7),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        height: 12,
                        width: double.infinity,
                        decoration: BoxDecoration(
                          color: tokens.surfaceSubtle,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                      const SizedBox(height: 5),
                      Container(
                        height: 10,
                        width: 68,
                        decoration: BoxDecoration(
                          color: tokens.surfaceSubtle,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Center(
                  child: Skeleton.ignore(
                    child: Text(
                      message,
                      style: TextStyle(fontSize: 12, color: tokens.textMuted),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// 构建列表后台刷新/切源期间的顶部轻量非阻塞提示条
  static Widget buildRefreshingBanner(BuildContext context, {String message = '加载中...'}) {
    final tokens = DeepUiTokens.of(context);
    return SafeArea(
      bottom: false,
      child: Align(
        alignment: Alignment.topCenter,
        child: Container(
          margin: const EdgeInsets.only(top: 10),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            color: tokens.surfaceElevated.withOpacity(0.94),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: tokens.borderStrong, width: 0.8),
            boxShadow: [
              BoxShadow(
                color: tokens.shadowColor,
                blurRadius: tokens.shadowElevatedBlur,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  valueColor: AlwaysStoppedAnimation(tokens.accent),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                message,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: tokens.textPrimary,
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
    final tokens = DeepUiTokens.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: BorderRadius.circular(tokens.radiusLg),
              border: Border.all(color: tokens.borderSubtle, width: 0.9),
              boxShadow: [
                BoxShadow(
                  color: tokens.shadowColor,
                  blurRadius: tokens.shadowElevatedBlur,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: tokens.accentSoft,
                    border: Border.all(color: tokens.borderStrong.withOpacity(0.35), width: 1),
                  ),
                  child: Center(
                    child: Icon(
                      isSubpage ? Icons.movie_filter_outlined : Icons.explore_outlined,
                      size: 34,
                      color: tokens.accent,
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  isSubpage ? '暂无选集 · 未获取到数据' : '视界辽阔 · 暂无数据',
                  style: TextStyle(
                    fontSize: 17.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                    color: tokens.textPrimary,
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
                    color: tokens.textMuted,
                  ),
                ),
                const SizedBox(height: 22),
                Wrap(
                  spacing: 10,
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
    final tokens = DeepUiTokens.of(context);
    return Center(
      child: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: BorderRadius.circular(tokens.radiusLg),
              border: Border.all(color: tokens.borderSubtle, width: 0.9),
              boxShadow: [
                BoxShadow(
                  color: tokens.shadowColor,
                  blurRadius: tokens.shadowElevatedBlur,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.amber.withOpacity(0.14),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.wifi_off_rounded, size: 34, color: Colors.amber),
                ),
                const SizedBox(height: 16),
                Text(
                  '视界数据获取异常',
                  style: TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w700,
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  errorMessage ?? '网络连接超时或规则沙箱求值失败',
                  textAlign: TextAlign.center,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, color: tokens.textMuted),
                ),
                const SizedBox(height: 20),
                Wrap(
                  spacing: 10,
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
        ),
      ),
    );
  }
}
