import 'package:flutter/material.dart';
import '../../../core/market/ink_wallet_service.dart';

/// 云通行证墨水钱包、每日签到 (+5 墨水) 与收支明细看板
class InkWalletCheckinCard extends StatefulWidget {
  const InkWalletCheckinCard({super.key});

  @override
  State<InkWalletCheckinCard> createState() => _InkWalletCheckinCardState();
}

class _InkWalletCheckinCardState extends State<InkWalletCheckinCard> {
  InkSummary? _summary;
  bool _loading = true;
  bool _checkingIn = false;

  @override
  void initState() {
    super.initState();
    InkWalletService.instance.addListener(_onServiceUpdated);
    _load();
  }

  @override
  void dispose() {
    InkWalletService.instance.removeListener(_onServiceUpdated);
    super.dispose();
  }

  void _onServiceUpdated() {
    if (mounted) {
      setState(() => _summary = InkWalletService.instance.cachedSummary);
    }
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final s = await InkWalletService.instance.fetchMySummary();
      if (mounted) setState(() => _summary = s);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _handleCheckIn() async {
    if (_checkingIn) return;
    setState(() => _checkingIn = true);
    try {
      final res = await InkWalletService.instance.dailyCheckIn();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.justCheckedIn
              ? '签到成功，获赠 +${res.rewardAmount} 墨水（当前余额 ${res.balance}）'
              : '今日已签到，当前墨水余额 ${res.balance}'),
        ),
      );
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: Colors.red.shade700, content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    } finally {
      if (mounted) setState(() => _checkingIn = false);
    }
  }

  Future<void> _openLedgerDialog() async {
    final items = await InkWalletService.instance.fetchLedger(pageSize: 30);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('墨水收支明细'),
        content: SizedBox(
          width: 380,
          height: 320,
          child: items.isEmpty
              ? const Center(child: Text('暂无墨水收支流水'))
              : ListView.separated(
                  itemCount: items.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, idx) {
                    final e = items[idx];
                    final isIncome = e.delta >= 0;
                    return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(e.remark ?? e.bizType, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                        '余额 ${e.balanceAfter}${e.burnedFee > 0 ? " · 含平台销毁 ${e.burnedFee} 墨水" : ""}',
                        style: const TextStyle(fontSize: 11),
                      ),
                      trailing: Text(
                        '${isIncome ? "+" : ""}${e.delta}',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: isIncome ? Colors.green.shade700 : Colors.redAccent,
                        ),
                      ),
                    );
                  },
                ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('关闭')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final summary = _summary;
    final checkedToday = summary?.checkedInToday == true;
    final balance = summary?.balance ?? 0;

    return Material(
      color: cs.secondaryContainer.withOpacity(0.32),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: cs.primary.withOpacity(0.14)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.water_drop_rounded, size: 19, color: cs.primary),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text('云通行证墨水', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                ),
                TextButton(
                  style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                  onPressed: _openLedgerDialog,
                  child: const Text('收支明细', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  _loading ? '余额加载中...' : '$balance 墨水',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: cs.primary),
                ),
                FilledButton.tonalIcon(
                  onPressed: (_checkingIn || checkedToday) ? null : _handleCheckIn,
                  icon: _checkingIn
                      ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                      : Icon(checkedToday ? Icons.check_circle_outline : Icons.event_available_rounded, size: 16),
                  label: Text(checkedToday ? '今日已签到' : '每日签到 +5 墨水'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '累计获得 ${summary?.totalEarned ?? 0} · 消费 ${summary?.totalSpent ?? 0}（用于社区规则导入，支持每日公开分享 +1 墨水，每日上限 20）',
              style: TextStyle(fontSize: 11.5, color: theme.hintColor),
            ),
          ],
        ),
      ),
    );
  }
}
