import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/config/app_settings.dart';
import '../../core/device/app_device_info_service.dart';
import '../../core/device/tv_edition_profile.dart';
import '../../core/updater/app_update_service.dart';
import '../../core/updater/changelog_parser.dart';
import '../pages/sync/post_update_changelog_dialog.dart';

/// 版本更新后首次启动自动展示一次更新日志的门禁组件（位于 UserAgreementGate 内侧）
class PostUpdateChangelogGate extends StatefulWidget {
  final Widget child;
  final GlobalKey<NavigatorState>? navigatorKey;
  final Future<String> Function()? versionLoader;
  final Future<String> Function()? markdownLoader;
  final bool enableInTests;

  const PostUpdateChangelogGate({
    super.key,
    required this.child,
    this.navigatorKey,
    this.versionLoader,
    this.markdownLoader,
    this.enableInTests = false,
  });

  /// 等待当前正在展示或待展示的版本更新日志门禁关闭，避免与首页冷启动新手引导抢占焦点
  static Future<void> waitUntilIdle() async {
    final c = _PostUpdateChangelogGateState._activeIdleCompleter;
    if (c != null && !c.isCompleted) {
      await c.future;
    }
  }

  @override
  State<PostUpdateChangelogGate> createState() =>
      _PostUpdateChangelogGateState();
}

class _PostUpdateChangelogGateState extends State<PostUpdateChangelogGate> {
  static Completer<void>? _activeIdleCompleter;
  bool _checked = false;
  bool _showing = false;
  bool _scheduled = false;

  static void _beginActiveGate() {
    if (_activeIdleCompleter == null || _activeIdleCompleter!.isCompleted) {
      _activeIdleCompleter = Completer<void>();
    }
  }

  static void _finishActiveGate() {
    final c = _activeIdleCompleter;
    if (c != null && !c.isCompleted) {
      c.complete();
    }
    _activeIdleCompleter = null;
  }

  bool get _skipInTestEnv {
    if (widget.enableInTests) return false;
    final bindingName = WidgetsBinding.instance.runtimeType.toString();
    return bindingName.contains('TestWidgetsFlutterBinding');
  }

  @override
  void initState() {
    super.initState();
    _scheduleCheck();
  }

  @override
  void didUpdateWidget(covariant PostUpdateChangelogGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_checked && !_showing) {
      _scheduleCheck();
    }
  }

  @override
  void dispose() {
    _finishActiveGate();
    super.dispose();
  }

  void _scheduleCheck() {
    if (_checked || _showing || _scheduled || _skipInTestEnv) return;
    _scheduled = true;
    _beginActiveGate();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      _maybeShowChangelog();
    });
  }

  Future<void> _maybeShowChangelog() async {
    if (!mounted || _checked || _showing || _skipInTestEnv || !TvEditionProfile.enableStartupChangelogGate) {
      if (!_showing && !_checked) _finishActiveGate();
      return;
    }
    final settings = AppSettings.instance;
    if (!settings.isInitialized || !settings.hasAcceptedUserAgreement) {
      _finishActiveGate();
      return;
    }

    _checked = true;
    try {
      final currentVersion = (widget.versionLoader != null
              ? await widget.versionLoader!()
              : (await AppDeviceInfoService.instance.getDeviceInfo())
                  .clientVersion)
          .trim();
      if (currentVersion.isEmpty ||
          settings.lastSeenAppVersion == currentVersion) {
        return;
      }
      unawaited(AppUpdateService.instance.cleanupStaleCache());

      final markdown = widget.markdownLoader != null
          ? await widget.markdownLoader!()
          : await rootBundle.loadString(ChangelogParser.assetPath);
      final weeks = ChangelogParser.parse(markdown);
      if (weeks.isEmpty || !mounted) return;

      final dialogContext = widget.navigatorKey?.currentContext ?? context;
      if (!dialogContext.mounted) return;

      _showing = true;
      await PostUpdateChangelogDialog.show(
        dialogContext,
        clientVersion: currentVersion,
        weeks: weeks,
        barrierDismissible: true,
      );
      await settings.markAppVersionSeen(currentVersion);
    } catch (_) {
      // 更新日志非关键阻塞路径，加载失败静默降级
    } finally {
      _showing = false;
      _finishActiveGate();
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = AppSettings.instance;
    return AnimatedBuilder(
      animation: settings,
      builder: (context, child) {
        if (!_checked &&
            !_showing &&
            settings.isInitialized &&
            settings.hasAcceptedUserAgreement) {
          _scheduleCheck();
        }
        return child!;
      },
      child: widget.child,
    );
  }
}
