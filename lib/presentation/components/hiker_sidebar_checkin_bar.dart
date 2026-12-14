import 'package:flutter/material.dart';
import '../../core/auth/cloud_auth_service.dart';
import '../../core/device/device_profile.dart';
import '../../core/market/ink_wallet_service.dart';
import 'tv_focusable_card.dart';

/// 侧边栏左侧顶部身份入口下方的紧凑型每日签到与墨水余额入口
class HikerSidebarCheckinBar extends StatefulWidget {
  final bool compact;
  final VoidCallback? onOpenCloudPassport;

  const HikerSidebarCheckinBar({
    super.key,
    this.compact = false,
    this.onOpenCloudPassport,
  });

  @override
  State<HikerSidebarCheckinBar> createState() => _HikerSidebarCheckinBarState();
}

class _HikerSidebarCheckinBarState extends State<HikerSidebarCheckinBar> {
  bool _checkingIn = false;
  bool _fetchedForUser = false;

  @override
  void initState() {
    super.initState();
    CloudAuthService.instance.addListener(_onStateChanged);
    InkWalletService.instance.addListener(_onStateChanged);
    _maybeLoadSummary();
  }

  @override
  void dispose() {
    CloudAuthService.instance.removeListener(_onStateChanged);
    InkWalletService.instance.removeListener(_onStateChanged);
    super.dispose();
  }

  void _onStateChanged() {
    if (!CloudAuthService.instance.isLoggedIn) {
      _fetchedForUser = false;
    } else {
      _maybeLoadSummary();
    }
    if (mounted) setState(() {});
  }

  void _maybeLoadSummary() {
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn || _fetchedForUser) return;
    if (InkWalletService.instance.cachedSummary != null) {
      _fetchedForUser = true;
      return;
    }
    _fetchedForUser = true;
    InkWalletService.instance.fetchMySummary();
  }

  Future<void> _handleTap() async {
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn) {
      widget.onOpenCloudPassport?.call();
      return;
    }
    final summary = InkWalletService.instance.cachedSummary;
    if (summary?.checkedInToday == true) {
      widget.onOpenCloudPassport?.call();
      return;
    }
    if (_checkingIn) return;
    setState(() => _checkingIn = true);
    try {
      final res = await InkWalletService.instance.dailyCheckIn();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 2),
            content: Text(
              res.justCheckedIn
                  ? '签到成功 +${res.rewardAmount} 墨水（当前余额 ${res.balance}）'
                  : '今日已签到（当前余额 ${res.balance} 墨水）',
            ),
          ),
        );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            backgroundColor: Colors.red.shade700,
            content: Text(e.toString().replaceFirst('Exception: ', '')),
          ),
        );
    } finally {
      if (mounted) setState(() => _checkingIn = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = CloudAuthService.instance;
    final ink = InkWalletService.instance;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isTv = DeviceProfile.isTv(context);

    final signedIn = auth.isLoggedIn;
    final summary = ink.cachedSummary;
    final checkedToday = signedIn && summary?.checkedInToday == true;
    final balance = summary?.balance;

    final String label;
    if (!signedIn) {
      label = widget.compact ? '登录签到' : '登录领墨水';
    } else if (checkedToday) {
      label = balance != null ? '已签到 · $balance' : '今日已签到';
    } else if (widget.compact) {
      label = balance != null ? '签到 · $balance' : '每日签到';
    } else {
      label = balance != null ? '签到 +5 · $balance' : '每日签到 +5';
    }

    final IconData iconData = !signedIn
        ? Icons.water_drop_outlined
        : (checkedToday ? Icons.check_circle_outline_rounded : Icons.event_available_rounded);
    final Color fgColor = !signedIn
        ? theme.hintColor
        : (checkedToday ? colors.onSurfaceVariant : colors.primary);
    final Color bgColor = !signedIn
        ? colors.surfaceContainerHighest.withOpacity(isDark ? 0.25 : 0.42)
        : (checkedToday
            ? colors.surfaceContainerHighest.withOpacity(isDark ? 0.30 : 0.50)
            : colors.primaryContainer.withOpacity(isDark ? 0.44 : 0.72));

    return TvFocusable(
      key: const ValueKey('sidebar_checkin_btn'),
      onTap: _handleTap,
      borderRadius: BorderRadius.circular(10),
      scaleMultiplier: isTv ? 1.04 : 1.02,
      child: Tooltip(
        message: !signedIn
            ? '点击登录云端通行证并签到'
            : (checkedToday ? '今日已签到，点击查看墨水钱包' : '点击每日签到领取 +5 墨水'),
        child: Container(
          height: isTv ? 38 : 30,
          padding: EdgeInsets.symmetric(horizontal: widget.compact ? 7 : 10),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: (!signedIn || checkedToday)
                  ? colors.outlineVariant.withOpacity(0.35)
                  : colors.primary.withOpacity(0.28),
            ),
          ),
          child: Row(
            children: [
              if (_checkingIn)
                SizedBox(
                  width: isTv ? 15 : 13,
                  height: isTv ? 15 : 13,
                  child: CircularProgressIndicator(strokeWidth: 2, color: colors.primary),
                )
              else
                Icon(iconData, size: isTv ? 16 : 14, color: fgColor),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: isTv ? 13 : (widget.compact ? 11 : 12),
                    fontWeight: checkedToday ? FontWeight.w500 : FontWeight.w600,
                    color: fgColor,
                  ),
                ),
              ),
              if (signedIn && !checkedToday && !widget.compact)
                Icon(Icons.water_drop_rounded, size: 12, color: colors.primary.withOpacity(0.8)),
            ],
          ),
        ),
      ),
    );
  }
}
