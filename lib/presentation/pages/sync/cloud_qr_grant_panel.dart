import 'dart:async';
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../../../core/auth/cloud_auth_qr_grant_helper.dart';
import '../../../core/auth/cloud_auth_qr_helper.dart';
import '../../../core/auth/cloud_auth_service.dart';

/// 已登录端出示反向授权二维码并接收目标端扫码回调的面板（无需手输配对码）
class CloudQrGrantPanel extends StatefulWidget {
  final Future<QrGrantCreateResult> Function({bool autoApprove})? createGrantFn;
  final Future<QrGrantSponsorStatus> Function(String ticket)? fetchStatusFn;
  final Future<void> Function(String ticket, {required bool replaceConfirmed})? confirmFn;
  final Future<void> Function(String ticket)? cancelFn;
  final VoidCallback? onAuthorized;

  const CloudQrGrantPanel({
    super.key,
    this.createGrantFn,
    this.fetchStatusFn,
    this.confirmFn,
    this.cancelFn,
    this.onAuthorized,
  });

  @override
  State<CloudQrGrantPanel> createState() => _CloudQrGrantPanelState();
}

class _CloudQrGrantPanelState extends State<CloudQrGrantPanel> {
  QrGrantCreateResult? _session;
  QrGrantSponsorStatus? _status;
  String? _error;
  bool _autoApprove = false;
  bool _busyAction = false;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    _initGrant();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<void> _initGrant() async {
    _pollTimer?.cancel();
    setState(() {
      _error = null;
      _status = null;
      _session = null;
      _busyAction = false;
    });
    try {
      final auth = CloudAuthService.instance;
      final created = widget.createGrantFn != null
          ? await widget.createGrantFn!(autoApprove: _autoApprove)
          : await CloudAuthQrGrantHelper.createGrant(auth: auth, autoApprove: _autoApprove);
      if (!mounted) return;
      setState(() {
        _session = created;
        _status = QrGrantSponsorStatus(
          status: 'PENDING',
          expiresIn: created.expiresIn,
          slotOccupied: false,
        );
      });
      _startPolling(created.ticket);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = CloudAuthQrHelper.formatError(e, fallback: '生成授权二维码失败'));
    }
  }

  void _startPolling(String ticket) {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
      if (!mounted || _busyAction) return;
      try {
        final next = widget.fetchStatusFn != null
            ? await widget.fetchStatusFn!(ticket)
            : await CloudAuthQrGrantHelper.fetchSponsorStatus(
                auth: CloudAuthService.instance,
                ticket: ticket,
              );
        if (!mounted) return;
        setState(() => _status = next);
        if (next.status == 'CONFIRMED' || next.status == 'CANCELLED' || next.status == 'EXPIRED') {
          _pollTimer?.cancel();
          if (next.status == 'CONFIRMED') {
            widget.onAuthorized?.call();
          }
        }
      } catch (_) {}
    });
  }

  Future<void> _handleConfirm() async {
    final ticket = _session?.ticket;
    if (ticket == null || _busyAction) return;
    setState(() => _busyAction = true);
    try {
      if (widget.confirmFn != null) {
        await widget.confirmFn!(ticket, replaceConfirmed: true);
      } else {
        await CloudAuthQrGrantHelper.confirmGrant(
          auth: CloudAuthService.instance,
          ticket: ticket,
          replaceConfirmed: true,
        );
      }
      if (!mounted) return;
      _pollTimer?.cancel();
      setState(() {
        _status = QrGrantSponsorStatus(
          status: 'CONFIRMED',
          expiresIn: _status?.expiresIn ?? 60,
          deviceType: _status?.deviceType,
          deviceName: _status?.deviceName,
          clientIp: _status?.clientIp,
          slotOccupied: _status?.slotOccupied ?? false,
          occupiedDeviceName: _status?.occupiedDeviceName,
        );
      });
      widget.onAuthorized?.call();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(CloudAuthQrHelper.formatError(e, fallback: '确认授权失败')), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  Future<void> _handleCancel() async {
    final ticket = _session?.ticket;
    if (ticket == null || _busyAction) return;
    setState(() => _busyAction = true);
    try {
      if (widget.cancelFn != null) {
        await widget.cancelFn!(ticket);
      } else {
        await CloudAuthQrGrantHelper.cancelGrant(auth: CloudAuthService.instance, ticket: ticket);
      }
      if (!mounted) return;
      _pollTimer?.cancel();
      setState(() {
        _status = const QrGrantSponsorStatus(status: 'CANCELLED', expiresIn: 0, slotOccupied: false);
      });
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final st = _status?.status ?? 'LOADING';
    final isTerminal = st == 'EXPIRED' || st == 'CANCELLED' || st == 'CONFIRMED' || _error != null;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '让待登录手机扫一扫直接登录',
                style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              Text(
                '对方扫码后将自动回调本端确认（无需手动输入 6 位配对码）',
                style: TextStyle(fontSize: 12.5, color: theme.colorScheme.onSurfaceVariant),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 18),
              if (st == 'CLAIMED' && _status != null)
                _buildCallbackConfirmCard(theme, _status!)
              else
                _buildQrBox(theme, st, isTerminal),
              const SizedBox(height: 14),
              if (_session != null && st == 'PENDING')
                Text(
                  '二维码有效期：${_status?.expiresIn ?? _session!.expiresIn}s',
                  style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurfaceVariant),
                ),
              const SizedBox(height: 8),
              SwitchListTile.adaptive(
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                value: _autoApprove,
                onChanged: (v) {
                  setState(() => _autoApprove = v);
                  _initGrant();
                },
                title: const Text('扫码后免二次确认直接登录', style: TextStyle(fontSize: 13)),
                subtitle: const Text('无同类型设备冲突时生效，节省一次确认回调', style: TextStyle(fontSize: 11.5)),
              ),
              const SizedBox(height: 8),
              FilledButton.tonalIcon(
                onPressed: _initGrant,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: Text(st == 'CONFIRMED' ? '继续授权下一台设备' : '刷新授权二维码'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildQrBox(ThemeData theme, String st, bool isTerminal) {
    const size = 216.0;
    return Container(
      width: size + 24,
      height: size + 24,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: theme.dividerColor.withOpacity(0.45)),
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 16, offset: const Offset(0, 6))],
      ),
      alignment: Alignment.center,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: theme.colorScheme.error, fontSize: 12.5)),
            )
          else if (_session != null && _session!.qrContent.isNotEmpty)
            QrImageView(data: _session!.qrContent, size: size, backgroundColor: Colors.white)
          else
            const CircularProgressIndicator(),
          if (isTerminal && _error == null)
            Container(
              width: size + 24,
              height: size + 24,
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.78),
                borderRadius: BorderRadius.circular(18),
              ),
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    st == 'CONFIRMED' ? Icons.check_circle_outline_rounded : Icons.refresh_rounded,
                    color: st == 'CONFIRMED' ? Colors.greenAccent : Colors.white,
                    size: 40,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    st == 'CONFIRMED'
                        ? '已通过回调确认授权！\n对方设备正在完成登录'
                        : (st == 'CANCELLED' ? '已取消本次授权' : '授权二维码已失效，请点击刷新'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCallbackConfirmCard(ThemeData theme, QrGrantSponsorStatus info) {
    return Card(
      elevation: 0,
      color: theme.colorScheme.primaryContainer.withOpacity(0.32),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: theme.colorScheme.primary.withOpacity(0.35)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.devices_rounded, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text('收到新设备扫码回调，请确认登录', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text('设备类型：${info.deviceType ?? "-"}'),
            const SizedBox(height: 4),
            Text('设备名称：${info.deviceName ?? "未命名设备"}'),
            const SizedBox(height: 4),
            Text('来源 IP：${info.clientIp ?? "unknown"}'),
            if (info.slotOccupied) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.orange.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '注意：同类型设备「${info.occupiedDeviceName ?? info.deviceType}」当前在线，确认授权将使其下线。',
                  style: const TextStyle(fontSize: 12, color: Colors.orange),
                ),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _busyAction ? null : _handleCancel,
                    child: const Text('拒绝授权'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: _busyAction ? null : _handleConfirm,
                    child: _busyAction
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Text('确认授权登录'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
