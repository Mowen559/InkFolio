import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/auth/cloud_auth_service.dart';
import '../../../core/auth/cloud_github_oauth_service.dart';
import '../../../core/config/community_support_links.dart';
import '../../../core/config/sponsor_config_service.dart';
import '../../../core/config/startup_support_prefs.dart';
import '../../../core/device/device_profile.dart';
import 'cloud_github_browser_auth_dialog.dart';
import 'contact_us_tile.dart';
import 'sponsor_author_page.dart';
import 'sponsor_qr_slot_card.dart';

class _StarRepoTarget {
  final String id;
  final String repo;
  final String subtitle;
  final String url;

  const _StarRepoTarget({
    required this.id,
    required this.repo,
    required this.subtitle,
    required this.url,
  });
}

const List<_StarRepoTarget> _kDefaultStarRepos = [
  _StarRepoTarget(
    id: 'desktop_releases',
    repo: 'Mowen559/deepcloud-releases',
    subtitle: '桌面发行版与版本更新仓库',
    url: CommunitySupportLinks.desktopReleasesUrl,
  ),
  _StarRepoTarget(
    id: 'seacloud_repo',
    repo: 'Mowen559/seacloud',
    subtitle: '跨端客户端源码与发行仓库',
    url: CommunitySupportLinks.seacloudRepoUrl,
  ),
];

/// 启动开源支持与点亮仓库合并弹窗：已登录且授权 public_repo 时支持后端代点 Star，否则一键补授权或网页兜底
class StartupSupportDialog extends StatefulWidget {
  final SponsorAssetLoader? assetLoaderOverride;
  final Future<bool> Function(Uri uri)? launcherOverride;
  final Future<GitHubStarStatus?> Function(String repo)? starStatusLoaderOverride;
  final Future<GitHubStarStatus?> Function(String repo)? starActionOverride;
  final Future<bool> Function()? authorizeStarScopeOverride;

  const StartupSupportDialog({
    super.key,
    this.assetLoaderOverride,
    this.launcherOverride,
    this.starStatusLoaderOverride,
    this.starActionOverride,
    this.authorizeStarScopeOverride,
  });

  static bool _isShowing = false;

  @visibleForTesting
  static void resetForTesting() => _isShowing = false;

  static Future<bool> showIfNeeded(
    BuildContext context, {
    bool enableInTests = false,
    DateTime? now,
    SponsorAssetLoader? assetLoaderOverride,
    Future<bool> Function(Uri uri)? launcherOverride,
  }) async {
    if (_isShowing) return false;
    final bindingName = WidgetsBinding.instance.runtimeType.toString();
    if (!enableInTests && bindingName.contains('TestWidgetsFlutterBinding')) return false;
    final shouldShow = await StartupSupportPrefs.instance.shouldShowToday(now: now);
    if (!shouldShow || !context.mounted) return false;
    await show(context, assetLoaderOverride: assetLoaderOverride, launcherOverride: launcherOverride);
    return true;
  }

  static Future<void> show(
    BuildContext context, {
    SponsorAssetLoader? assetLoaderOverride,
    Future<bool> Function(Uri uri)? launcherOverride,
    Future<GitHubStarStatus?> Function(String repo)? starStatusLoaderOverride,
    Future<GitHubStarStatus?> Function(String repo)? starActionOverride,
    Future<bool> Function()? authorizeStarScopeOverride,
  }) async {
    if (_isShowing || !context.mounted) return;
    _isShowing = true;
    try {
      await StartupSupportPrefs.instance.ensureLoaded();
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: true,
        builder: (_) => StartupSupportDialog(
          assetLoaderOverride: assetLoaderOverride,
          launcherOverride: launcherOverride,
          starStatusLoaderOverride: starStatusLoaderOverride,
          starActionOverride: starActionOverride,
          authorizeStarScopeOverride: authorizeStarScopeOverride,
        ),
      );
    } finally {
      _isShowing = false;
    }
  }

  @override
  State<StartupSupportDialog> createState() => _StartupSupportDialogState();
}

class _StartupSupportDialogState extends State<StartupSupportDialog> {
  Future<Uint8List?>? _bundledAfdianFuture;
  final Map<String, GitHubStarStatus> _remoteStatus = {};
  final Set<String> _busyRepos = {};

  @override
  void initState() {
    super.initState();
    unawaited(_refreshRemoteStarStatuses());
  }

  @override
  void dispose() {
    StartupSupportDialog._isShowing = false;
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bundle = DefaultAssetBundle.of(context);
    _bundledAfdianFuture ??= _loadBundledQrBytes(bundle, CommunitySupportLinks.afdianQrAssetPath);
  }

  Future<Uint8List?> _loadBundledQrBytes(AssetBundle bundle, String assetPath) async {
    try {
      final data = widget.assetLoaderOverride != null
          ? await widget.assetLoaderOverride!(assetPath)
          : await bundle.load(assetPath);
      return data?.buffer.asUint8List();
    } catch (_) {
      return null;
    }
  }

  bool get _hasCloudSession =>
      widget.starStatusLoaderOverride != null ||
      (CloudAuthService.instance.isLoggedIn && !CloudAuthService.instance.isOfflineOnlyMode);

  Future<void> _refreshRemoteStarStatuses() async {
    if (!_hasCloudSession) return;
    for (final target in _kDefaultStarRepos) {
      try {
        final status = await (widget.starStatusLoaderOverride != null
            ? widget.starStatusLoaderOverride!(target.repo)
            : CloudGitHubOAuthService.fetchStarStatus(auth: CloudAuthService.instance, repo: target.repo));
        if (!mounted || status == null) continue;
        setState(() => _remoteStatus[target.repo] = status);
        await StartupSupportPrefs.instance.markRepoStarred(target.repo, starred: status.starred);
      } catch (_) {}
    }
  }

  Future<bool> _authorizeWithStarScope() async {
    if (widget.authorizeStarScopeOverride != null) {
      return widget.authorizeStarScopeOverride!();
    }
    final auth = CloudAuthService.instance;
    if (!auth.isLoggedIn || auth.isOfflineOnlyMode) return false;
    final dio = Dio(BaseOptions(connectTimeout: const Duration(seconds: 12), receiveTimeout: const Duration(seconds: 30)));
    final pkce = CloudGitHubOAuthService.generatePkcePair();
    final nonce = CloudGitHubOAuthService.generateNonce();
    final issued = await CloudGitHubOAuthService.requestAuthUrl(
      dio: dio,
      serverBaseUrl: auth.serverBaseUrl,
      nonce: nonce,
      codeChallenge: pkce.challenge,
      starScope: true,
    );
    if (!mounted) return false;
    final cb = await launchGitHubAuthorizationFlow(
      context,
      dio: dio,
      serverBaseUrl: auth.serverBaseUrl,
      authorizationUrl: issued.authorizationUrl,
      state: issued.state,
      codeChallenge: pkce.challenge,
    );
    if (cb == null || cb.hasError || !cb.hasCode) return false;
    await CloudGitHubOAuthService.bindSocialAccount(
      auth: auth,
      provider: 'github',
      code: cb.code!,
      state: cb.state!,
      codeVerifier: pkce.verifier,
    );
    return true;
  }

  Future<void> _onStarTap(_StarRepoTarget target) async {
    if (_busyRepos.contains(target.repo)) return;
    final remote = _remoteStatus[target.repo];
    final canCallBackend = widget.starActionOverride != null || _hasCloudSession;

    if (canCallBackend) {
      setState(() => _busyRepos.add(target.repo));
      try {
        // 已连接但缺少 public_repo 权限 -> 引导一键补授权后再直接点亮
        if (remote != null && remote.connected && !remote.canStar) {
          final granted = await _authorizeWithStarScope();
          if (!granted) {
            if (mounted) _showToast('未完成 GitHub 点星授权，已改为打开仓库页面');
            await _openRepoFallback(target);
            return;
          }
        }
        final res = await (widget.starActionOverride != null
            ? widget.starActionOverride!(target.repo)
            : CloudGitHubOAuthService.starRepository(auth: CloudAuthService.instance, repo: target.repo));
        if (res != null) {
          if (mounted) setState(() => _remoteStatus[target.repo] = res);
          if (res.starred) {
            await StartupSupportPrefs.instance.markRepoStarred(target.repo, starred: true);
            if (mounted) _showToast('已成功点亮 ${target.repo} 小星星');
            return;
          }
          if (!res.canStar && res.connected && widget.authorizeStarScopeOverride != null) {
            final granted = await _authorizeWithStarScope();
            if (granted) {
              final retry = await (widget.starActionOverride != null
                  ? widget.starActionOverride!(target.repo)
                  : CloudGitHubOAuthService.starRepository(auth: CloudAuthService.instance, repo: target.repo));
              if (retry != null && retry.starred) {
                if (mounted) setState(() => _remoteStatus[target.repo] = retry);
                await StartupSupportPrefs.instance.markRepoStarred(target.repo, starred: true);
                if (mounted) _showToast('已成功点亮 ${target.repo} 小星星');
                return;
              }
            }
          }
        }
      } catch (_) {
        // 网络/服务端异常静默降级至网页打开
      } finally {
        if (mounted) setState(() => _busyRepos.remove(target.repo));
      }
    }
    await _openRepoFallback(target);
  }

  Future<void> _openRepoFallback(_StarRepoTarget target) async {
    if (!mounted) return;
    await CommunitySupportLinks.openExternalLink(
      context,
      url: target.url,
      label: target.repo,
      launcherOverride: widget.launcherOverride,
    );
  }

  void _showToast(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 2), behavior: SnackBarBehavior.floating),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isTv = DeviceProfile.isTv(context);
    final maxHeight = MediaQuery.sizeOf(context).height * 0.84;

    return Dialog(
      key: const ValueKey('startup_support_dialog'),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 480, maxHeight: maxHeight),
        child: ValueListenableBuilder<SponsorConfigSnapshot>(
          valueListenable: SponsorConfigService.instance.configNotifier,
          builder: (context, cfg, _) {
            final slot = SponsorSlotSpec(
              cardKey: const ValueKey('startup_support_afdian_slot'),
              title: cfg.title,
              badge: cfg.badge,
              scanHint: cfg.scanHint,
              assetPath: CommunitySupportLinks.afdianQrAssetPath,
              accent: const Color(0xFF946CE6),
              icon: Icons.bolt_rounded,
            );
            final qrFuture = (cfg.hasCloudQr && cfg.qrBytes != null && cfg.qrBytes!.isNotEmpty)
                ? Future<Uint8List?>.value(cfg.qrBytes)
                : _bundledAfdianFuture!;

            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildHeroCard(theme, isDark, cfg),
                        const SizedBox(height: 12),
                        _buildStarRepoCard(theme, isDark, isTv),
                        const SizedBox(height: 12),
                        if (cfg.enabled)
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(flex: 3, child: SponsorQrSlotCard(spec: slot, future: qrFuture, embedded: true)),
                              const SizedBox(width: 8),
                              Expanded(flex: 2, child: CommunityLinksBanner(launcherOverride: widget.launcherOverride, vertical: true)),
                            ],
                          )
                        else
                          CommunityLinksBanner(launcherOverride: widget.launcherOverride),
                        const SizedBox(height: 10),
                        Text(
                          '赞赏完全自愿，不解锁任何付费特权。DeepCloud 将持续保持开源免费与纯白盒中立沙箱定位。',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: isTv ? 12 : 11, color: theme.colorScheme.onSurface.withAlpha(135)),
                        ),
                      ],
                    ),
                  ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                  child: Row(
                    children: [
                      TextButton.icon(
                        key: const ValueKey('startup_support_dismiss_today_btn'),
                        onPressed: () async {
                          await StartupSupportPrefs.instance.dismissForToday();
                          if (context.mounted) Navigator.of(context).pop();
                        },
                        icon: const Icon(Icons.visibility_off_outlined, size: 16),
                        label: const Text('今日不再提示'),
                      ),
                      const Spacer(),
                      FilledButton.tonal(
                        key: const ValueKey('startup_support_close_btn'),
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('关闭'),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildHeroCard(ThemeData theme, bool isDark, SponsorConfigSnapshot cfg) {
    const accent = Color(0xFF946CE6);
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: accent.withAlpha(isDark ? 36 : 18),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accent.withAlpha(isDark ? 85 : 55)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('感谢支持 DeepCloud 开源开发', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          Text(cfg.subtitle, style: TextStyle(fontSize: 12, height: 1.4, color: theme.colorScheme.onSurface.withAlpha(180))),
        ],
      ),
    );
  }

  Widget _buildStarRepoCard(ThemeData theme, bool isDark, bool isTv) {
    const amber = Color(0xFFD97706);
    return Container(
      key: const ValueKey('startup_support_star_card'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: amber.withAlpha(isDark ? 28 : 14),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: amber.withAlpha(isDark ? 80 : 52)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.star_rounded, size: 18, color: amber),
              const SizedBox(width: 6),
              const Expanded(child: Text('点亮开源仓库', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700))),
              Text('GitHub Star', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: amber.withAlpha(220))),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            _hasCloudSession
                ? '已登录云端通行证，支持绑定 GitHub 后在软件内一键点亮。'
                : '如果项目对您有帮助，欢迎前往 GitHub 点亮小星星鼓励持续维护。',
            style: TextStyle(fontSize: isTv ? 12 : 11.5, color: theme.colorScheme.onSurface.withAlpha(170)),
          ),
          const SizedBox(height: 10),
          ValueListenableBuilder<Set<String>>(
            valueListenable: StartupSupportPrefs.instance.starredReposNotifier,
            builder: (context, starredSet, _) => Column(
              children: [
                for (var i = 0; i < _kDefaultStarRepos.length; i++) ...[
                  if (i > 0) const SizedBox(height: 8),
                  _buildStarRepoRow(
                    theme,
                    isDark,
                    _kDefaultStarRepos[i],
                    _remoteStatus[_kDefaultStarRepos[i].repo] != null
                        ? _remoteStatus[_kDefaultStarRepos[i].repo]!.starred
                        : starredSet.contains(StartupSupportPrefs.normalizeRepoName(_kDefaultStarRepos[i].repo)),
                    _remoteStatus[_kDefaultStarRepos[i].repo],
                    _busyRepos.contains(_kDefaultStarRepos[i].repo),
                    amber,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStarRepoRow(ThemeData theme, bool isDark, _StarRepoTarget target, bool isStarred, GitHubStarStatus? remote, bool isBusy, Color amber) {
    final btnLabel = isStarred ? '已点亮' : (remote?.canStar == true ? '一键点亮' : (remote?.connected == true ? '授权点亮' : '去点亮'));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: isDark ? theme.colorScheme.surface.withAlpha(190) : Colors.white.withAlpha(230),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: isStarred ? amber.withAlpha(120) : (isDark ? Colors.white12 : Colors.black12)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(target.repo, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(target.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: theme.hintColor)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (isStarred)
            FilledButton.tonalIcon(
              key: ValueKey('startup_star_btn_${target.id}'),
              onPressed: () => unawaited(_openRepoFallback(target)),
              style: FilledButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4)),
              icon: Icon(Icons.check_circle_rounded, size: 15, color: amber),
              label: Text(btnLabel, style: const TextStyle(fontSize: 12)),
            )
          else
            FilledButton.icon(
              key: ValueKey('startup_star_btn_${target.id}'),
              onPressed: isBusy ? null : () => unawaited(_onStarTap(target)),
              style: FilledButton.styleFrom(
                backgroundColor: amber,
                foregroundColor: Colors.white,
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              ),
              icon: isBusy
                  ? const SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.star_rounded, size: 15),
              label: Text(btnLabel, style: const TextStyle(fontSize: 12)),
            ),
        ],
      ),
    );
  }
}
