import 'package:flutter/material.dart';

/// 桌面开发调试形态切换悬浮胶囊（支持展开、极简折叠与贴边收起，避免遮挡右下角内容）
class DeviceSimulatorFloatingPill extends StatelessWidget {
  final List<({IconData icon, String label, bool selected, VoidCallback onTap})> items;
  final IconData activeIcon;
  final String activeLabel;
  final bool expanded;
  final bool hidden;
  final VoidCallback onExpand;
  final VoidCallback onCollapse;
  final VoidCallback onHide;
  final VoidCallback onShow;

  const DeviceSimulatorFloatingPill({
    super.key,
    required this.items,
    required this.activeIcon,
    required this.activeLabel,
    required this.expanded,
    required this.hidden,
    required this.onExpand,
    required this.onCollapse,
    required this.onHide,
    required this.onShow,
  });

  @override
  Widget build(BuildContext context) {
    if (hidden) {
      return Tooltip(
        message: '展开设备切换器',
        child: Material(
          color: const Color(0xFF1E293B).withOpacity(0.55),
          borderRadius: const BorderRadius.horizontal(left: Radius.circular(14)),
          child: InkWell(
            borderRadius: const BorderRadius.horizontal(left: Radius.circular(14)),
            onTap: onShow,
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 4, vertical: 10),
              child: Icon(Icons.chevron_left_rounded, size: 16, color: Colors.white70),
            ),
          ),
        ),
      );
    }

    if (!expanded) {
      return Material(
        color: const Color(0xFF1E293B).withOpacity(0.82),
        borderRadius: BorderRadius.circular(24),
        elevation: 6,
        child: InkWell(
          borderRadius: BorderRadius.circular(24),
          onTap: onExpand,
          onLongPress: onHide,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: Colors.white.withOpacity(0.14), width: 1),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(activeIcon, size: 15, color: Colors.white),
                const SizedBox(width: 4),
                Text(
                  activeLabel,
                  style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
                ),
                const SizedBox(width: 2),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onHide,
                  child: const Padding(
                    padding: EdgeInsets.only(left: 2),
                    child: Icon(Icons.chevron_right_rounded, size: 14, color: Colors.white60),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B).withOpacity(0.92),
        borderRadius: BorderRadius.circular(30),
        border: Border.all(color: Colors.white.withOpacity(0.14), width: 1),
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.3), blurRadius: 20, offset: const Offset(0, 8))],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final item in items)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: item.onTap,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                    decoration: BoxDecoration(
                      color: item.selected ? const Color(0xFF4F46E5) : Colors.transparent,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      children: [
                        Icon(item.icon, size: 15, color: item.selected ? Colors.white : Colors.white70),
                        const SizedBox(width: 5),
                        Text(
                          item.label,
                          style: TextStyle(
                            color: item.selected ? Colors.white : Colors.white70,
                            fontSize: 12,
                            fontWeight: item.selected ? FontWeight.bold : FontWeight.normal,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          const SizedBox(width: 2),
          Semantics(
            label: '收起切换条',
            button: true,
            child: IconButton(
              icon: const Icon(Icons.close_rounded, size: 16, color: Colors.white60),
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
              padding: EdgeInsets.zero,
              onPressed: onCollapse,
            ),
          ),
        ],
      ),
    );
  }
}
