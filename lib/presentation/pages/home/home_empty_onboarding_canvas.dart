import 'package:flutter/material.dart';
import '../../components/tv_focusable_card.dart';
import '../../theme/deep_ui_tokens.dart';

/// 合规零内置白盒空规则极简引导画布（替代直接落入代码工坊）。
class HomeEmptyOnboardingCanvas extends StatelessWidget {
  final VoidCallback onOpenImport;
  final VoidCallback onOpenMarket;

  const HomeEmptyOnboardingCanvas({
    super.key,
    required this.onOpenImport,
    required this.onOpenMarket,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = DeepUiTokens.of(context);
    final isDark = tokens.brightness == Brightness.dark;

    return Center(
      key: const ValueKey('home_empty_onboarding_canvas'),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
            decoration: BoxDecoration(
              color: tokens.surface.withOpacity(tokens.surfaceMode == 'solid' ? 1.0 : (isDark ? 0.78 : 0.88)),
              borderRadius: BorderRadius.circular(tokens.radiusCard),
              border: Border.all(color: tokens.borderSubtle),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(color: tokens.accentSoft, borderRadius: BorderRadius.circular(16)),
                  child: Icon(Icons.layers_outlined, size: 28, color: tokens.accent),
                ),
                const SizedBox(height: 16),
                Text(
                  '暂无已安装规则',
                  style: TextStyle(fontSize: 17 * tokens.textScale, fontWeight: FontWeight.w700, color: tokens.textPrimary),
                ),
                const SizedBox(height: 8),
                Text(
                  '客户端默认纯净无预置源，请导入本地规则或前往市场添加',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12.5 * tokens.textScale, color: tokens.textMuted),
                ),
                const SizedBox(height: 22),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: [
                    TvFocusable(
                      key: const ValueKey('empty_import_rule_btn'),
                      borderRadius: BorderRadius.circular(tokens.radiusSm),
                      onTap: onOpenImport,
                      child: FilledButton.icon(
                        onPressed: onOpenImport,
                        icon: const Icon(Icons.file_open_rounded, size: 17),
                        label: const Text('导入规则'),
                      ),
                    ),
                    TvFocusable(
                      key: const ValueKey('empty_market_btn'),
                      borderRadius: BorderRadius.circular(tokens.radiusSm),
                      onTap: onOpenMarket,
                      child: OutlinedButton.icon(
                        onPressed: onOpenMarket,
                        icon: const Icon(Icons.storefront_rounded, size: 17),
                        label: const Text('规则市场'),
                      ),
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
