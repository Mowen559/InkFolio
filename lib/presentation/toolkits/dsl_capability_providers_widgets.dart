import 'package:flutter/material.dart';
import '../../core/toolkits/dsl_capability_install_helper.dart';
import '../components/tv_focusable_card.dart';

class CapabilityProviderTile extends StatelessWidget {
  final CapabilityProviderEntry entry;
  final bool allowToggle;
  final bool compact;
  final bool busy;
  final VoidCallback onOpen;
  final ValueChanged<bool> onToggle;

  const CapabilityProviderTile({
    super.key,
    required this.entry,
    required this.allowToggle,
    required this.compact,
    required this.busy,
    required this.onOpen,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final d = entry.descriptor;
    return TvFocusable(
      scaleMultiplier: 1.0,
      borderRadius: BorderRadius.circular(compact ? 12 : 10),
      showFocusBorder: true,
      focusBorderColor: theme.colorScheme.primary,
      onTap: onOpen,
      builder: (_, focused) => Container(
        margin: compact ? const EdgeInsets.only(top: 6) : EdgeInsets.zero,
        padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 16, vertical: compact ? 9 : 12),
        decoration: BoxDecoration(
          color: focused
              ? theme.dividerColor.withOpacity(0.45)
              : (compact ? theme.colorScheme.surfaceContainerHighest.withOpacity(0.32) : Colors.transparent),
          borderRadius: BorderRadius.circular(compact ? 12 : 0),
        ),
        child: Row(
          children: [
            if (!compact) ...[
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: (entry.enabled ? const Color(0xFF3B82F6) : theme.hintColor).withOpacity(0.16),
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Icon(
                  Icons.layers_rounded,
                  size: 15,
                  color: entry.enabled ? const Color(0xFF3B82F6) : theme.hintColor,
                ),
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    d.description.isNotEmpty ? d.description : d.pipeline,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: entry.enabled ? theme.colorScheme.onSurface : theme.hintColor,
                    ),
                  ),
                  Text(
                    '${d.role} · ${d.providerId}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                  ),
                ],
              ),
            ),
            if (allowToggle) ...[
              const SizedBox(width: 6),
              ExcludeFocus(
                child: Transform.scale(
                  scale: 0.8,
                  child: Switch.adaptive(value: entry.enabled, onChanged: busy ? null : onToggle),
                ),
              ),
            ],
            Icon(Icons.chevron_right_rounded, size: 18, color: theme.hintColor),
          ],
        ),
      ),
    );
  }
}

class CapabilityStatusBadge extends StatelessWidget {
  final String text;
  final Color color;

  const CapabilityStatusBadge({super.key, required this.text, required this.color});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(color: color.withOpacity(0.14), borderRadius: BorderRadius.circular(999)),
        child: Text(text, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: color)),
      );
}

class CapabilityActionChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool primary;
  final VoidCallback? onTap;

  const CapabilityActionChip({
    super.key,
    required this.icon,
    required this.label,
    this.primary = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    return TvFocusable(
      scaleMultiplier: 1.03,
      borderRadius: BorderRadius.circular(999),
      showFocusBorder: true,
      focusBorderColor: accent,
      onTap: onTap,
      builder: (_, focused) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: primary
              ? accent
              : (focused
                  ? theme.dividerColor.withOpacity(0.5)
                  : theme.colorScheme.surfaceContainerHighest.withOpacity(0.45)),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: primary ? theme.colorScheme.onPrimary : theme.colorScheme.onSurface),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: primary ? theme.colorScheme.onPrimary : theme.colorScheme.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
