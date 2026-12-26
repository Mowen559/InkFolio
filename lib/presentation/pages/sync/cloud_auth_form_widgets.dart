import 'dart:async';

import 'package:flutter/material.dart';
import '../../../core/auth/cloud_auth_profile_helper.dart';
import '../../../core/auth/cloud_auth_service.dart';
import '../../../core/auth/cloud_invite_quota_service.dart';
import '../../../core/market/cloud_share_drive_service.dart';
import '../../../core/market/community_plaza_service.dart';
import 'cloud_auth_header_actions.dart';
import 'cloud_bind_email_dialog.dart';
import 'cloud_developer_apps_page.dart';
import 'cloud_github_binding_tile.dart';
import 'cloud_invite_redeem_card.dart';
import 'cloud_profile_edit_dialog.dart';
import 'cloud_qr_scanner_page.dart';
import 'cloud_share_drive_page.dart';
import 'ink_wallet_checkin_card.dart';

/// 云端通行证已登录卡片视图（含规则云空间额度与个人邀请码管理）
class CloudAuthLoggedInView extends StatefulWidget {
  final CloudAuthService auth;
  final VoidCallback onLoggedOut;

  const CloudAuthLoggedInView({super.key, required this.auth, required this.onLoggedOut});

  @override
  State<CloudAuthLoggedInView> createState() => _CloudAuthLoggedInViewState();
}

class _CloudAuthLoggedInViewState extends State<CloudAuthLoggedInView> {
  MyInviteSummaryInfo? _inviteSummary;
  CloudShareDriveSummary? _driveSummary;
  int? _followerCount;
  bool _loadingMeta = true;

  @override
  void initState() {
    super.initState();
    _loadAccountQuotas();
  }

  Future<void> _loadAccountQuotas() async {
    setState(() => _loadingMeta = true);
    // 资料刷新独立异步执行，避免测试 stub 或未就绪本地库阻塞/打断邀请与云盘额度加载
    unawaited(widget.auth.refreshUserEmail().catchError((_) => false));
    try {
      final uid = int.tryParse(widget.auth.userId ?? '');
      final results = await Future.wait([
        CloudInviteQuotaService.instance.fetchMyInviteSummary().catchError((_) => null),
        CloudShareDriveService.instance.fetchMyDrive().catchError((_) => const CloudShareDriveSummary(
              usedBytes: 0,
              quotaBytes: 0,
              remainingBytes: 0,
              quotaEnabled: false,
              files: [],
            )),
        if (uid != null && uid > 0)
          CommunityPlazaService.instance.fetchAuthorProfile(uid).then<AuthorPlazaProfile?>((p) => p).catchError((_) => null),
      ]);
      if (!mounted) return;
      final profile = results.length > 2 ? results[2] as AuthorPlazaProfile? : null;
      setState(() {
        _inviteSummary = results[0] as MyInviteSummaryInfo?;
        _driveSummary = results[1] as CloudShareDriveSummary?;
        _followerCount = profile?.followerCount;
      });
    } finally {
      if (mounted) setState(() => _loadingMeta = false);
    }
  }

  static String _fmtBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final summary = _inviteSummary;
    final drive = _driveSummary;
    final quotaBytes = drive?.quotaBytes ?? summary?.effectiveStorageQuotaBytes ?? 0;
    final usedBytes = drive?.usedBytes ?? 0;
    final progress = quotaBytes > 0 ? (usedBytes / quotaBytes).clamp(0.0, 1.0) : 0.0;
    final inviteRedeemed = summary?.inviteRedeemed ?? drive?.inviteRedeemed ?? false;
    final isOverQuota = drive?.overQuota == true;
    final expireHint = formatQuotaExpireText(summary?.nearestExpireAt ?? drive?.quotaExpireAt);
    final driveSubtext = isOverQuota
        ? '空间已超限，仅可删减或扩容'
        : (expireHint.isNotEmpty
            ? '最近到期 $expireHint'
            : ((summary?.rewardGrantedBytes ?? 0) > 0
                ? '含邀新返奖 ${_fmtBytes(summary!.rewardGrantedBytes)}'
                : '管理原生规则分享与压缩备份'));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. 顶部账号身份与在线状态（窄屏自动换行避免 340px 手机溢出）
        LayoutBuilder(
          builder: (context, headerConstraints) {
            final isNarrowHeader = headerConstraints.maxWidth < 330;
            final statusPill = Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.green.withOpacity(0.10),
                borderRadius: BorderRadius.circular(20),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.circle, size: 7, color: Colors.green),
                  SizedBox(width: 5),
                  Text(
                    '已连接',
                    style: TextStyle(fontSize: 11.5, color: Colors.green, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            );
            final identityRow = Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary.withOpacity(0.10),
                    shape: BoxShape.circle,
                  ),
                  child: CloudUserProfile.isSafeAvatarUrl(widget.auth.avatar)
                      ? ClipOval(
                          child: Image.network(
                            widget.auth.avatar!.trim(),
                            width: 44,
                            height: 44,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) =>
                                Icon(Icons.person_rounded, color: theme.colorScheme.primary, size: 22),
                          ),
                        )
                      : Icon(Icons.person_rounded, color: theme.colorScheme.primary, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              widget.auth.username ?? '已登录用户',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700),
                            ),
                          ),
                          const SizedBox(width: 6),
                          CloudAuthFollowerBadge(
                            userId: widget.auth.userId,
                            username: widget.auth.username ?? '已登录用户',
                            avatar: widget.auth.avatar,
                            followerCount: _followerCount,
                            onChanged: _loadAccountQuotas,
                            onCountSynced: (count) {
                              if (mounted) setState(() => _followerCount = count);
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        (widget.auth.email?.isNotEmpty ?? false)
                            ? '已绑邮箱：${widget.auth.email}'
                            : '官方服务中枢 · 未绑定安全邮箱',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: theme.hintColor),
                      ),
                    ],
                  ),
                ),
                if (!isNarrowHeader) ...[
                  const SizedBox(width: 6),
                  const CloudAuthMyInviteButton(),
                  const SizedBox(width: 8),
                  statusPill,
                ],
              ],
            );
            if (!isNarrowHeader) return identityRow;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                identityRow,
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const CloudAuthMyInviteButton(),
                    statusPill,
                  ],
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 16),

        const InkWalletCheckinCard(),
        const SizedBox(height: 12),

        // 2. 规则云空间：整卡可点击的柔和配额看板（告别硬框+实心巨块按键堆叠）
        Material(
          color: theme.colorScheme.primary.withOpacity(0.05),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: theme.colorScheme.primary.withOpacity(0.14)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => const CloudShareDrivePage()))
                  .then((_) => _loadAccountQuotas());
            },
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.cloud_outlined, size: 18, color: theme.colorScheme.primary),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text('规则云空间', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                      ),
                      Text(
                        _loadingMeta ? '查询中...' : '${_fmtBytes(usedBytes)} / ${_fmtBytes(quotaBytes)}',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 6,
                      backgroundColor: theme.colorScheme.primary.withOpacity(0.10),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          driveSubtext,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: isOverQuota ? theme.colorScheme.error : theme.hintColor,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '管理空间',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(Icons.chevron_right_rounded, size: 17, color: theme.colorScheme.primary),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),

        // 2.5 未兑换邀请码时提供 1 次补填激活云空间入口（个人邀请码管理已独立收敛至侧边栏「我的邀请」）
        if (!_loadingMeta && !inviteRedeemed) ...[
          const SizedBox(height: 12),
          CloudInviteRedeemCard(onRedeemed: _loadAccountQuotas),
        ],
        const SizedBox(height: 12),

        // 3.5 开发者应用（单点登录 OIDC 自助申请入口）
        Material(
          color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.35),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: theme.dividerColor.withOpacity(0.35)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const CloudDeveloperAppsPage()),
              );
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Icon(Icons.vpn_key_outlined, size: 19, color: theme.colorScheme.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('开发者应用（单点登录）', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                        Text(
                          '为小程序申请 OIDC 凭据，支持已登录墨海直接登录',
                          style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded, size: 18, color: theme.hintColor),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        CloudProfileActionTile(auth: widget.auth),
        const SizedBox(height: 10),
        CloudBindEmailActionTile(currentEmail: widget.auth.email),
        const SizedBox(height: 10),
        CloudGitHubBindingTile(auth: widget.auth),
        const SizedBox(height: 16),

        // 4. 底部轻量并排操作栏（去重且主次分明）
        Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 44,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: theme.colorScheme.primary.withOpacity(0.10),
                    foregroundColor: theme.colorScheme.primary,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
                  label: const Text('扫码授权设备', maxLines: 1, overflow: TextOverflow.ellipsis),
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const CloudQrScannerPage()),
                    );
                  },
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: SizedBox(
                height: 44,
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.logout_rounded, size: 18),
                  label: const Text('退出登录', maxLines: 1, overflow: TextOverflow.ellipsis),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: theme.colorScheme.error,
                    backgroundColor: theme.colorScheme.error.withOpacity(0.03),
                    side: BorderSide(color: theme.colorScheme.error.withOpacity(0.32)),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: () async {
                    await widget.auth.logout();
                    widget.onLoggedOut();
                  },
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// 图形验证码输入组件
class CloudCaptchaField extends StatelessWidget {
  final TextEditingController controller;
  final CloudCaptchaPayload? captcha;
  final bool isLoading;
  final VoidCallback onRefresh;

  const CloudCaptchaField({
    super.key,
    required this.controller,
    required this.captcha,
    required this.isLoading,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: controller,
            maxLength: 6,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(
              labelText: '验证码',
              hintText: '请输入4位验证码',
              counterText: '',
              border: OutlineInputBorder(),
              prefixIcon: Icon(Icons.verified_user_outlined),
              isDense: true,
            ),
          ),
        ),
        const SizedBox(width: 10),
        InkWell(
          onTap: isLoading ? null : onRefresh,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            height: 48,
            width: 110,
            decoration: BoxDecoration(
              border: Border.all(color: theme.dividerColor),
              borderRadius: BorderRadius.circular(8),
              color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.3),
            ),
            alignment: Alignment.center,
            child: isLoading
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : (captcha?.imageBytes != null
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: Image.memory(captcha!.imageBytes!, height: 42, width: 104, fit: BoxFit.contain),
                      )
                    : Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.refresh, size: 16, color: theme.colorScheme.primary),
                          const SizedBox(width: 4),
                          Text('换一张', style: TextStyle(fontSize: 12, color: theme.colorScheme.primary)),
                        ],
                      )),
          ),
        ),
      ],
    );
  }
}

/// 启动登录门禁底部的持久化离线模式进入区
class CloudAuthOfflineGateFooter extends StatelessWidget {
  final bool submitting;
  final VoidCallback onEnterOffline;
  const CloudAuthOfflineGateFooter({super.key, required this.submitting, required this.onEnterOffline});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        const Divider(height: 24),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            icon: const Icon(Icons.cloud_off_outlined, size: 18),
            label: const Text('暂不登录，离线模式进入'),
            onPressed: submitting ? null : onEnterOffline,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '离线模式可直接使用本地规则、外部口令与 dccloud:// 分享码，后续可在侧边栏随时登录云通行证。',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 11.5, color: Theme.of(context).hintColor),
        ),
      ],
    );
  }
}
