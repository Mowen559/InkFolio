import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/auth/cloud_invite_quota_service.dart';
import 'cloud_invite_list_items.dart';

/// 个人邀请码分享与双向奖励明细卡片（无发码权限时自动隐藏）
class CloudMyInviteCard extends StatefulWidget {
  final MyInviteSummaryInfo summary;
  final bool creating;
  final VoidCallback onCreateInvite;

  const CloudMyInviteCard({
    super.key,
    required this.summary,
    required this.creating,
    required this.onCreateInvite,
  });

  @override
  State<CloudMyInviteCard> createState() => _CloudMyInviteCardState();
}

class _CloudMyInviteCardState extends State<CloudMyInviteCard> {
  bool _showAllCodes = false;
  bool _showAllRecords = false;

  static String _fmtRule(int bytes, int? days) {
    final sizeText = formatInviteBytes(bytes);
    if (bytes > 0 && days != null && days > 0) return '$sizeText（$days 天）';
    return sizeText;
  }

  String _buildRewardCopy(MyInviteSummaryInfo s) {
    if (s.inviteGrantBytes <= 0 && s.inviteRewardBytes <= 0) return '当前邀请码不含空间奖励';
    if (s.inviteGrantBytes > 0 && s.inviteRewardBytes > 0) {
      return '好友获 ${_fmtRule(s.inviteGrantBytes, s.inviteGrantDays)} · 您返奖 ${_fmtRule(s.inviteRewardBytes, s.inviteRewardDays)}';
    }
    if (s.inviteRewardBytes > 0) return '每邀 1 位返奖 ${_fmtRule(s.inviteRewardBytes, s.inviteRewardDays)}';
    return '好友注册即获 ${_fmtRule(s.inviteGrantBytes, s.inviteGrantDays)}';
  }

  List<String> _buildPolicyTags(MyInviteSummaryInfo s) => [
        if (s.inviteRewardMaxCount > 0) '返奖上限 ${s.inviteRewardMaxCount} 次',
        s.inviteChildQuotaLifetime > 0 ? '被邀人可再发 ${s.inviteChildQuotaLifetime} 码' : '被邀人不可再发码',
      ];

  List<InviteCodeEntry> _sortedCodes(List<InviteCodeEntry> raw) {
    final copy = List<InviteCodeEntry>.from(raw);
    copy.sort((a, b) {
      final aAvail = isInviteCodeAvailable(a) ? 0 : 1;
      final bAvail = isInviteCodeAvailable(b) ? 0 : 1;
      return aAvail != bAvail ? aAvail.compareTo(bAvail) : b.usedCount.compareTo(a.usedCount);
    });
    return copy;
  }

  Future<void> _copyCode(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('已复制邀请码：$code')));
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.summary;
    if (s.lifetimeQuota <= 0) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final canCreate = !widget.creating && s.remainingInviteQuota > 0;
    final sortedCodes = _sortedCodes(s.codes);
    final visibleCodes = _showAllCodes ? sortedCodes : sortedCodes.take(5).toList();
    final visibleRecords = _showAllRecords ? s.records : s.records.take(5).toList();
    final availCount = sortedCodes.where(isInviteCodeAvailable).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildOverviewCard(theme, colors, s, canCreate),
        if (sortedCodes.isNotEmpty) ...[
          const SizedBox(height: 10),
          InviteSectionCard(
            title: '邀请码列表',
            trailing: Text('可用 $availCount/${sortedCodes.length}', style: TextStyle(fontSize: 11, color: theme.hintColor)),
            footer: sortedCodes.length > 5
                ? _expandFooter(_showAllCodes, sortedCodes.length, () => setState(() => _showAllCodes = !_showAllCodes), colors)
                : null,
            children: [
              for (var i = 0; i < visibleCodes.length; i++) ...[
                if (i > 0) const SizedBox(height: 6),
                InviteCodeRow(code: visibleCodes[i], onCopy: () => _copyCode(visibleCodes[i].code)),
              ],
            ],
          ),
        ],
        if (s.records.isNotEmpty) ...[
          const SizedBox(height: 10),
          InviteSectionCard(
            title: '返奖明细',
            trailing: Text('${s.records.length} 条', style: TextStyle(fontSize: 11, color: theme.hintColor)),
            footer: s.records.length > 5
                ? _expandFooter(_showAllRecords, s.records.length, () => setState(() => _showAllRecords = !_showAllRecords), colors)
                : null,
            children: [
              for (var i = 0; i < visibleRecords.length; i++) ...[
                if (i > 0) Divider(height: 10, thickness: 0.6, color: colors.outlineVariant.withOpacity(0.35)),
                InviteRecordRow(record: visibleRecords[i]),
              ],
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildOverviewCard(ThemeData theme, ColorScheme colors, MyInviteSummaryInfo s, bool canCreate) {
    final policyTags = _buildPolicyTags(s);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        border: Border.all(color: colors.outlineVariant.withOpacity(0.55)),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.confirmation_number_outlined, size: 16, color: colors.primary),
              const SizedBox(width: 6),
              const Expanded(
                child: Text('我的邀请码', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(width: 6),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: canCreate ? colors.primary : colors.surfaceContainerHighest,
                  foregroundColor: canCreate ? colors.onPrimary : theme.hintColor,
                  disabledBackgroundColor: colors.surfaceContainerHighest,
                  disabledForegroundColor: theme.hintColor,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  textStyle: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                ),
                onPressed: canCreate ? widget.onCreateInvite : null,
                icon: Icon(s.remainingInviteQuota > 0 ? Icons.add_rounded : Icons.block_rounded, size: 14),
                label: Text(widget.creating ? '生成中' : (s.remainingInviteQuota > 0 ? '生成' : '已发完')),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: _statTile(theme, colors, '剩余额度', '${s.remainingInviteQuota}/${s.lifetimeQuota}', s.remainingInviteQuota > 0)),
              const SizedBox(width: 8),
              Expanded(child: _statTile(theme, colors, '累计返奖', formatInviteBytes(s.rewardGrantedBytes), s.rewardGrantedBytes > 0)),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
            decoration: BoxDecoration(color: colors.surfaceContainerHighest.withOpacity(0.45), borderRadius: BorderRadius.circular(9)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_buildRewardCopy(s), style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: colors.onSurfaceVariant)),
                if (policyTags.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Wrap(spacing: 6, runSpacing: 4, children: [for (final tag in policyTags) Text(tag, style: TextStyle(fontSize: 10.5, color: theme.hintColor))]),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _statTile(ThemeData theme, ColorScheme colors, String label, String value, bool highlight) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: highlight ? colors.primaryContainer.withOpacity(0.32) : colors.surfaceContainerHighest.withOpacity(0.35),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, color: theme.hintColor)),
          const SizedBox(height: 2),
          Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: highlight ? colors.primary : colors.onSurface)),
        ],
      ),
    );
  }

  Widget _expandFooter(bool expanded, int total, VoidCallback onTap, ColorScheme colors) {
    return Center(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          child: Text(expanded ? '收起' : '展开全部 ($total)', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: colors.primary)),
        ),
      ),
    );
  }
}
