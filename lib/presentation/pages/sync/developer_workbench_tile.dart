import 'package:flutter/material.dart';
import '../../../core/device/device_profile.dart';
import '../../components/tv_focusable_card.dart';
import '../market_page.dart';
import '../workbench/code_workbench_page.dart';

/// 设置页底部的「代码编译工作台 (IDE)」入口卡片（从侧边抽屉收敛至此）
class DeveloperWorkbenchTile extends StatelessWidget {
  final bool isDark;

  const DeveloperWorkbenchTile({super.key, required this.isDark});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isTv = DeviceProfile.isTv(context);

    return TvFocusable(
      borderRadius: BorderRadius.circular(14),
      scaleMultiplier: isTv ? 1.03 : 1.01,
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => Scaffold(
            appBar: AppBar(title: const Text('代码编译工作台')),
            body: CodeWorkbenchPage(
              onOpenMarket: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const MarketPage()),
              ),
            ),
          ),
        ),
      ),
      builder: (context, isFocused) {
        final cardBg = isFocused
            ? (isDark
                ? theme.colorScheme.primary.withAlpha(55)
                : theme.colorScheme.primaryContainer.withAlpha(160))
            : (isDark ? theme.colorScheme.surface : Colors.white);
        final cardBorder = isFocused
            ? Border.all(color: theme.colorScheme.primary, width: isTv ? 2.5 : 2.0)
            : Border.all(
                color: isDark ? Colors.white12 : Colors.grey.withAlpha(50),
                width: 1.0,
              );

        return Container(
          padding: EdgeInsets.symmetric(horizontal: isTv ? 20 : 16, vertical: isTv ? 16 : 14),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(14),
            border: cardBorder,
          ),
          child: Row(
            children: [
              Container(
                padding: EdgeInsets.all(isTv ? 12 : 10),
                decoration: BoxDecoration(
                  color: Colors.blueGrey.withAlpha(isFocused ? 50 : 25),
                  borderRadius: BorderRadius.circular(isTv ? 12 : 10),
                ),
                child: Icon(Icons.terminal_rounded, color: Colors.blueGrey, size: isTv ? 26 : 22),
              ),
              SizedBox(width: isTv ? 16 : 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '代码编译工作台 (IDE)',
                      style: TextStyle(
                        fontSize: isTv ? 16 : 14.5,
                        fontWeight: isFocused ? FontWeight.bold : FontWeight.w600,
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '高级开发者工具：多语言代码调试、运行与编译器环境配置',
                      style: TextStyle(
                        fontSize: isTv ? 13 : 12,
                        color: theme.colorScheme.onSurface.withAlpha(140),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.blueGrey.withAlpha(24),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Text(
                  '开发者',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: Colors.blueGrey,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
