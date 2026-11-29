import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/config/app_settings.dart';
import '../../core/config/user_agreement_content.dart';
import '../../core/device/device_profile.dart';
import '../../core/window/window_service.dart';
import 'tv_focusable_card.dart';

/// 首次安装 / 未确认当前版本用户协议时的全端强制确认门禁
class UserAgreementGate extends StatelessWidget {
  final Widget child;
  final VoidCallback? onExitApp;

  const UserAgreementGate({
    super.key,
    required this.child,
    this.onExitApp,
  });

  Future<void> _handleExit() async {
    if (onExitApp != null) {
      onExitApp!();
      return;
    }
    if (WindowService.isDesktop) {
      await WindowService.close();
    } else {
      await SystemNavigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = AppSettings.instance;
    return AnimatedBuilder(
      animation: settings,
      builder: (context, _) {
        if (!settings.isInitialized) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator(strokeWidth: 2.5)),
          );
        }
        if (settings.hasAcceptedUserAgreement) {
          return child;
        }
        return PopScope(
          canPop: false,
          child: _UserAgreementPromptView(
            onAccept: settings.acceptUserAgreement,
            onDecline: _handleExit,
          ),
        );
      },
    );
  }
}

class _UserAgreementPromptView extends StatefulWidget {
  final Future<void> Function() onAccept;
  final Future<void> Function() onDecline;

  const _UserAgreementPromptView({
    required this.onAccept,
    required this.onDecline,
  });

  @override
  State<_UserAgreementPromptView> createState() => _UserAgreementPromptViewState();
}

class _UserAgreementPromptViewState extends State<_UserAgreementPromptView> {
  bool _submitting = false;

  Future<void> _confirm() async {
    if (_submitting) return;
    setState(() => _submitting = true);
    try {
      await widget.onAccept();
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isTv = DeviceProfile.isTv(context);
    final isDesktop = DeviceProfile.isDesktop(context);

    return Scaffold(
      backgroundColor: isDark ? theme.colorScheme.surface : const Color(0xFFF4F6FA),
      body: SafeArea(
        child: Stack(
          children: [
            if (isDesktop && WindowService.isWindows)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: 36,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onPanStart: (_) => WindowService.startDragging(),
                ),
              ),
            Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: isTv ? 720 : 560),
                child: Padding(
                  padding: EdgeInsets.all(isTv ? 28 : 18),
                  child: _buildCard(theme, isDark, isTv),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCard(ThemeData theme, bool isDark, bool isTv) {
    return Container(
      decoration: BoxDecoration(
        color: isDark ? theme.colorScheme.surfaceContainerHigh : Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isDark ? Colors.white12 : Colors.black.withAlpha(18),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(isDark ? 70 : 20),
            blurRadius: 28,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildHeader(theme, isDark, isTv),
          const Divider(height: 1),
          Flexible(child: _buildSectionsList(theme, isTv)),
          const Divider(height: 1),
          _buildFooter(theme, isTv),
        ],
      ),
    );
  }

  Widget _buildHeader(ThemeData theme, bool isDark, bool isTv) {
    return Padding(
      padding: EdgeInsets.fromLTRB(isTv ? 26 : 20, isTv ? 22 : 18, isTv ? 26 : 20, 14),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: theme.colorScheme.primary.withAlpha(isDark ? 50 : 24),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(Icons.verified_user_outlined, color: theme.colorScheme.primary, size: isTv ? 28 : 24),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  UserAgreementContent.title,
                  style: TextStyle(fontSize: isTv ? 20 : 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                Text(
                  '墨海云笈 · 协议版本 v${UserAgreementContent.version}（更新于 ${UserAgreementContent.effectiveDate}）',
                  style: TextStyle(fontSize: isTv ? 13 : 12, color: theme.colorScheme.onSurface.withAlpha(150)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionsList(ThemeData theme, bool isTv) {
    return SingleChildScrollView(
      padding: EdgeInsets.symmetric(horizontal: isTv ? 26 : 20, vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            UserAgreementContent.summary,
            style: TextStyle(
              fontSize: isTv ? 15 : 13.5,
              height: 1.55,
              fontWeight: FontWeight.w500,
              color: theme.colorScheme.onSurface.withAlpha(220),
            ),
          ),
          const SizedBox(height: 14),
          ...UserAgreementContent.sections.map((section) => Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      section.title,
                      style: TextStyle(
                        fontSize: isTv ? 15 : 13.5,
                        fontWeight: FontWeight.bold,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      section.body,
                      style: TextStyle(
                        fontSize: isTv ? 14 : 12.5,
                        height: 1.55,
                        color: theme.colorScheme.onSurface.withAlpha(190),
                      ),
                    ),
                  ],
                ),
              )),
        ],
      ),
    );
  }

  Widget _buildFooter(ThemeData theme, bool isTv) {
    return Padding(
      padding: EdgeInsets.fromLTRB(isTv ? 26 : 20, 14, isTv ? 26 : 20, isTv ? 22 : 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '点击“同意并继续”即表示您已阅读并接受上述全部条款，不同意将无法进入应用。',
            style: TextStyle(fontSize: isTv ? 13 : 11.5, color: theme.colorScheme.onSurface.withAlpha(150)),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: TvFocusable(
                  borderRadius: BorderRadius.circular(12),
                  showFocusBorder: false,
                  onTap: _submitting ? null : () => widget.onDecline(),
                  builder: (_, isFocused) => Container(
                    width: double.infinity,
                    alignment: Alignment.center,
                    padding: EdgeInsets.symmetric(vertical: isTv ? 14 : 12),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isFocused ? theme.colorScheme.primary : theme.colorScheme.outline,
                        width: isFocused ? 2 : 1,
                      ),
                    ),
                    child: Text(
                      '不同意并退出',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: isFocused ? theme.colorScheme.primary : theme.colorScheme.onSurface,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TvFocusable(
                  autoFocus: true,
                  borderRadius: BorderRadius.circular(12),
                  showFocusBorder: false,
                  onTap: _submitting ? null : _confirm,
                  builder: (_, isFocused) => Container(
                    width: double.infinity,
                    alignment: Alignment.center,
                    padding: EdgeInsets.symmetric(vertical: isTv ? 14 : 12),
                    decoration: BoxDecoration(
                      color: _submitting ? theme.colorScheme.primary.withAlpha(150) : theme.colorScheme.primary,
                      borderRadius: BorderRadius.circular(12),
                      border: isFocused ? Border.all(color: Colors.white, width: 2) : null,
                    ),
                    child: Text(
                      _submitting ? '正在进入...' : '同意并继续',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: theme.colorScheme.onPrimary,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
