import 'package:flutter/material.dart';

import '../../core/bootstrap/app_startup_coordinator.dart';

class AppStartupGate extends StatelessWidget {
  final AppStartupCoordinator coordinator;
  final Future<void> Function() onRetry;
  final Widget child;

  const AppStartupGate({
    super.key,
    required this.coordinator,
    required this.onRetry,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: coordinator,
        builder: (context, _) => coordinator.isReady
            ? child
            : AppStartupStatusView(
                hasFailed: coordinator.hasFailed,
                onRetry: onRetry,
              ),
      );
}

class AppStartupStatusView extends StatelessWidget {
  final bool hasFailed;
  final Future<void> Function() onRetry;

  const AppStartupStatusView({
    super.key,
    required this.hasFailed,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.water_drop_rounded, size: 44, color: colors.primary),
                const SizedBox(height: 16),
                Text('墨海云笈', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 10),
                Text(
                  hasFailed ? '本地服务未能启动，数据未被更改。' : '正在准备本地数据…',
                  style: Theme.of(context).textTheme.bodyMedium,
                  textAlign: TextAlign.center,
                ),
                if (hasFailed) ...[
                  const SizedBox(height: 18),
                  FilledButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('重新尝试'),
                  ),
                ] else ...[
                  const SizedBox(height: 18),
                  const CircularProgressIndicator(strokeWidth: 2.5),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class AppStartupHomeRoute extends StatelessWidget {
  final AppStartupCoordinator coordinator;
  final Widget Function() homeBuilder;

  const AppStartupHomeRoute({
    super.key,
    required this.coordinator,
    required this.homeBuilder,
  });

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: coordinator,
        builder: (_, __) =>
            coordinator.isReady ? homeBuilder() : const SizedBox.shrink(),
      );
}
