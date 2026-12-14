import 'package:flutter/material.dart';
import '../../../core/dsl/dsl_role_dispatcher.dart';

/// 规则仓库卡片与能力底座共享的能力角色中文胶囊组
class MarketCapabilityTags extends StatelessWidget {
  final List<String> roles;
  final bool isCapabilityBase;
  final int maxTags;

  const MarketCapabilityTags({
    super.key,
    required this.roles,
    this.isCapabilityBase = false,
    this.maxTags = 4,
  });

  @override
  Widget build(BuildContext context) {
    final cleanRoles = roles.map((r) => r.trim()).where((r) => r.isNotEmpty).toList();
    if (!isCapabilityBase && cleanRoles.isEmpty) {
      return const SizedBox.shrink();
    }
    final cs = Theme.of(context).colorScheme;
    final visible = cleanRoles.take(maxTags).toList();
    final extra = cleanRoles.length - visible.length;

    return Wrap(
      spacing: 5,
      runSpacing: 4,
      children: [
        if (isCapabilityBase)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: cs.tertiaryContainer.withOpacity(0.75),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              '能力底座',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: cs.onTertiaryContainer,
              ),
            ),
          ),
        for (final role in visible)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: cs.primaryContainer.withOpacity(0.55),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              DslRoleDispatcher.roleDisplayName(role),
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: cs.onPrimaryContainer,
              ),
            ),
          ),
        if (extra > 0)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text('+$extra 项能力', style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant)),
          ),
      ],
    );
  }
}
