import 'package:flutter/material.dart';

/// 单步向导操作栏；手机端把状态与主操作分层，桌面端保持单行。
class WizardBottomActionBar extends StatelessWidget {
  const WizardBottomActionBar({
    super.key,
    required this.pickedCount,
    required this.canGoPrev,
    required this.isLastStep,
    required this.isBusy,
    required this.isOnboardingFlow,
    required this.onPrev,
    required this.onSkipStep,
    required this.onPrimaryAction,
    required this.onContinueInBackground,
  });

  final int pickedCount;
  final bool canGoPrev;
  final bool isLastStep;
  final bool isBusy;
  final bool isOnboardingFlow;
  final VoidCallback onPrev;
  final VoidCallback onSkipStep;
  final VoidCallback onPrimaryAction;
  final VoidCallback onContinueInBackground;

  String get _primaryLabel => pickedCount > 0
      ? (isLastStep ? '初始化并完成' : '初始化并下一步')
      : (isLastStep ? '完成向导' : '继续下一步');

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 620;
          return Container(
            width: double.infinity,
            padding: EdgeInsets.fromLTRB(
                compact ? 16 : 20, 12, compact ? 16 : 20, 12),
            decoration: BoxDecoration(
              color: cs.surface,
              border: Border(
                  top: BorderSide(color: cs.outlineVariant.withOpacity(0.7))),
            ),
            child: compact ? _buildCompact(context) : _buildWide(context),
          );
        },
      ),
    );
  }

  Widget _buildCompact(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildStatusLine(context, showSkip: !isBusy),
          const SizedBox(height: 8),
          if (isBusy)
            SizedBox(width: double.infinity, child: _backgroundButton())
          else
            Row(
              children: [
                if (canGoPrev) ...[
                  OutlinedButton.icon(
                    onPressed: onPrev,
                    icon: const Icon(Icons.arrow_back_rounded, size: 17),
                    label: const Text('上一步'),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(child: _primaryButton()),
              ],
            ),
        ],
      );

  Widget _buildStatusLine(BuildContext context, {required bool showSkip}) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final status = isBusy
        ? '正在执行本步初始化'
        : (pickedCount > 0 ? '$pickedCount 项待初始化' : '当前无待安装项');
    return Row(
      children: [
        if (isBusy)
          SizedBox(
              width: 17,
              height: 17,
              child:
                  CircularProgressIndicator(strokeWidth: 2, color: cs.primary))
        else
          Icon(Icons.checklist_rounded, size: 18, color: cs.primary),
        const SizedBox(width: 8),
        Expanded(
          child: Text(status,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall
                  ?.copyWith(fontWeight: FontWeight.w600)),
        ),
        if (showSkip)
          TextButton(
            onPressed: onSkipStep,
            style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8)),
            child: Text(isLastStep ? '跳过并完成' : '跳过本步'),
          ),
      ],
    );
  }

  Widget _buildWide(BuildContext context) => Row(
        children: [
          Expanded(child: _buildStatusLine(context, showSkip: false)),
          if (!isBusy && canGoPrev) ...[
            OutlinedButton(onPressed: onPrev, child: const Text('上一步')),
            const SizedBox(width: 8),
          ],
          if (!isBusy) ...[
            TextButton(
                onPressed: onSkipStep,
                child: Text(isLastStep ? '跳过并完成' : '跳过本步')),
            const SizedBox(width: 8),
          ],
          isBusy ? _backgroundButton() : _primaryButton(),
        ],
      );

  Widget _primaryButton() => FilledButton.icon(
        key: const ValueKey('bootstrap_start_btn'),
        onPressed: onPrimaryAction,
        icon: const Icon(Icons.arrow_forward_rounded, size: 18),
        label: Text(_primaryLabel),
      );

  Widget _backgroundButton() => OutlinedButton.icon(
        onPressed: onContinueInBackground,
        icon: const Icon(Icons.open_in_new_rounded, size: 17),
        label: Text(isOnboardingFlow ? '后台继续并下一步' : '转入后台继续'),
      );
}
