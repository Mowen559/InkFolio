import 'package:flutter/material.dart';
import '../../core/network/managed_proxy_runtime_service.dart';

/// 宿主顶栏全局受管代理状态胶囊（未安装/未运行且无异常时自动折叠零占位）
class ManagedProxyStatusPill extends StatelessWidget {
  final bool onHero;

  const ManagedProxyStatusPill({super.key, this.onHero = false});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ManagedProxyRuntimeService.instance,
      builder: (context, _) {
        final svc = ManagedProxyRuntimeService.instance;
        final snap = svc.buildStatusSnapshot();
        final installed = snap['installed'] == true;
        final running = snap['running'] == true;
        final downloading = snap['downloading'] == true;
        final lastErr = '${snap['lastError'] ?? ''}'.trim();
        if (!installed && !running && !downloading && lastErr.isEmpty) {
          return const SizedBox.shrink();
        }

        final isDark = Theme.of(context).brightness == Brightness.dark;
        final Color dotColor;
        final String label;
        if (downloading) {
          final pct = snap['downloadProgress'] is num
              ? '${((snap['downloadProgress'] as num) * 100).round()}%'
              : '...';
          dotColor = Colors.lightBlueAccent;
          label = '内核 $pct';
        } else if (running) {
          dotColor = const Color(0xFF22C55E);
          label = '代理 :${snap['mixedPort']}';
        } else if (lastErr.isNotEmpty) {
          dotColor = const Color(0xFFEF4444);
          label = '代理异常';
        } else {
          dotColor = Colors.grey;
          label = '代理已停';
        }

        return Padding(
          padding: const EdgeInsets.only(right: 6),
          child: InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: () => _showQuickSheet(context, snap),
            child: Container(
              height: 26,
              padding: const EdgeInsets.symmetric(horizontal: 9),
              decoration: BoxDecoration(
                color: onHero
                    ? Colors.black.withOpacity(0.36)
                    : (isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.05)),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: running
                      ? dotColor.withOpacity(0.5)
                      : (onHero ? Colors.white.withOpacity(0.24) : Colors.grey.withOpacity(0.25)),
                  width: 0.8,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(width: 7, height: 7, decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle)),
                  const SizedBox(width: 5),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: onHero
                          ? Colors.white.withOpacity(0.94)
                          : (isDark ? Colors.white.withOpacity(0.88) : const Color(0xFF334155)),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  void _showQuickSheet(BuildContext context, Map<String, dynamic> snap) {
    final svc = ManagedProxyRuntimeService.instance;
    final running = snap['running'] == true;
    final sysProxy = snap['systemProxyEnabled'] == true;
    final autoStart = snap['autoStartOnLaunch'] == true;
    final engine = '${snap['engineId'] ?? 'mihomo'}';
    final err = '${snap['lastError'] ?? ''}'.trim();

    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '受管代理 · $engine (${running ? "127.0.0.1:${snap['mixedPort']}" : "已停止"})',
                      style: Theme.of(ctx).textTheme.titleSmall,
                    ),
                  ),
                  FilledButton.tonal(
                    onPressed: () async {
                      Navigator.pop(ctx);
                      if (running) {
                        await svc.stop();
                      } else {
                        await svc.restoreLastConfigIfAvailable();
                      }
                    },
                    child: Text(running ? '停止代理' : '快速恢复'),
                  ),
                ],
              ),
              if (err.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(err, style: TextStyle(fontSize: 12, color: Theme.of(ctx).colorScheme.error)),
              ],
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                children: [
                  for (final item in const [
                    ('smart', 'rule', '智能分流'),
                    ('force_proxy', 'rule', 'Clash 规则'),
                    ('force_proxy', 'global', '全局代理'),
                    ('direct', 'direct', '直连'),
                  ])
                    ChoiceChip(
                      label: Text(item.$3),
                      selected: snap['appRoutingMode'] == item.$1 && snap['clashMode'] == item.$2,
                      onSelected: (_) async {
                        await svc.setRoutingMode(appRoutingMode: item.$1, clashMode: item.$2);
                        if (ctx.mounted) Navigator.pop(ctx);
                      },
                    ),
                ],
              ),
              const SizedBox(height: 6),
              SwitchListTile.adaptive(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text('同步系统代理（含内置浏览器）'),
                value: sysProxy,
                onChanged: running ? (v) async { await svc.setSystemProxyEnabled(v); if (ctx.mounted) Navigator.pop(ctx); } : null,
              ),
              SwitchListTile.adaptive(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text('启动应用时自动恢复代理'),
                value: autoStart,
                onChanged: (v) async {
                  await svc.setAutoStart(v);
                  if (ctx.mounted) Navigator.pop(ctx);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
