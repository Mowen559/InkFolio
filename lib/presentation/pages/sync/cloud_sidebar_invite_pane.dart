import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/auth/cloud_auth_service.dart';
import '../../../core/auth/cloud_invite_quota_service.dart';
import 'cloud_invite_redeem_card.dart';
import 'cloud_my_invite_card.dart';

/// 侧边栏嵌入式「我的邀请」二级面板（复用 CloudMyInviteCard 与 CloudInviteRedeemCard）
class CloudSidebarInvitePane extends StatefulWidget {
  final VoidCallback? onOpenCloudPassport;
  final Future<MyInviteSummaryInfo?> Function()? fetchSummaryOverride;
  final Future<InviteCodeEntry> Function()? createInviteOverride;

  const CloudSidebarInvitePane({
    super.key,
    this.onOpenCloudPassport,
    this.fetchSummaryOverride,
    this.createInviteOverride,
  });

  @override
  State<CloudSidebarInvitePane> createState() => _CloudSidebarInvitePaneState();
}

class _CloudSidebarInvitePaneState extends State<CloudSidebarInvitePane> {
  MyInviteSummaryInfo? _summary;
  bool _loading = false;
  bool _creating = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    CloudAuthService.instance.addListener(_onAuthChanged);
    if (CloudAuthService.instance.isLoggedIn) {
      _loadSummary();
    }
  }

  @override
  void dispose() {
    CloudAuthService.instance.removeListener(_onAuthChanged);
    super.dispose();
  }

  void _onAuthChanged() {
    if (!mounted) return;
    if (CloudAuthService.instance.isLoggedIn) {
      _loadSummary();
    } else {
      setState(() {
        _summary = null;
        _error = null;
        _loading = false;
      });
    }
  }

  Future<void> _loadSummary() async {
    if (!CloudAuthService.instance.isLoggedIn) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = widget.fetchSummaryOverride != null
          ? await widget.fetchSummaryOverride!()
          : await CloudInviteQuotaService.instance.fetchMyInviteSummary();
      if (!mounted) return;
      setState(() => _summary = res);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _createInvite() async {
    setState(() => _creating = true);
    try {
      final created = widget.createInviteOverride != null
          ? await widget.createInviteOverride!()
          : await CloudInviteQuotaService.instance.createMyInviteCode();
      await Clipboard.setData(ClipboardData(text: created.code));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已生成并复制个人邀请码：${created.code}')),
      );
      await _loadSummary();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: Colors.red.shade700, content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final auth = CloudAuthService.instance;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
          child: Row(
            children: [
              Icon(Icons.confirmation_number_outlined, size: 18, color: theme.colorScheme.primary),
              const SizedBox(width: 8),
              const Expanded(
                child: Text('我的邀请', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
              ),
              if (auth.isLoggedIn)
                IconButton(
                  tooltip: '刷新邀请数据',
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  visualDensity: VisualDensity.compact,
                  onPressed: _loading ? null : _loadSummary,
                ),
            ],
          ),
        ),
        Divider(height: 1, color: theme.dividerColor.withOpacity(0.18)),
        Expanded(child: _buildBody(context, theme, auth)),
      ],
    );
  }

  Widget _buildBody(BuildContext context, ThemeData theme, CloudAuthService auth) {
    if (!auth.isLoggedIn) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.confirmation_number_outlined, size: 38, color: theme.colorScheme.primary.withOpacity(0.65)),
              const SizedBox(height: 10),
              const Text('登录后管理我的邀请码', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Text(
                '登录云端通行证即可生成、复制个人邀请码并查看邀新返奖明细。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: theme.hintColor),
              ),
              if (widget.onOpenCloudPassport != null) ...[
                const SizedBox(height: 14),
                FilledButton.icon(
                  onPressed: widget.onOpenCloudPassport,
                  icon: const Icon(Icons.login_rounded, size: 17),
                  label: const Text('前往登录'),
                ),
              ],
            ],
          ),
        ),
      );
    }

    if (_loading && _summary == null) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }

    if (_error != null && _summary == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_error!, textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: theme.colorScheme.error)),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _loadSummary,
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('重试加载'),
              ),
            ],
          ),
        ),
      );
    }

    final summary = _summary;
    return ListView(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 14),
      children: [
        if (summary != null && summary.lifetimeQuota > 0)
          CloudMyInviteCard(
            summary: summary,
            creating: _creating,
            onCreateInvite: _createInvite,
          )
        else
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              border: Border.all(color: theme.colorScheme.outlineVariant),
              borderRadius: BorderRadius.circular(14),
              color: theme.colorScheme.surfaceContainerHighest.withAlpha(110),
            ),
            child: Row(
              children: [
                Icon(Icons.info_outline_rounded, size: 18, color: theme.hintColor),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '当前账号暂未开通个人发码额度（剩余 0/0），请联系管理员分配或通过高一级邀请通道开通。',
                    style: TextStyle(fontSize: 12.5, color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
              ],
            ),
          ),
        if (summary != null && !summary.inviteRedeemed) ...[
          const SizedBox(height: 12),
          CloudInviteRedeemCard(onRedeemed: _loadSummary),
        ],
      ],
    );
  }
}
