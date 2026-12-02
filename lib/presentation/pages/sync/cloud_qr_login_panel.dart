import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../../../core/auth/cloud_auth_qr_helper.dart';
import '../../../core/auth/cloud_auth_service.dart';
import 'cloud_qr_claim_scanner_page.dart';

/// 跨端扫码登录被扫端面板（适配 Flutter PC 与 TV 大屏遥控器焦点）
class CloudQrLoginPanel extends StatefulWidget {
  final bool isTv;
  final VoidCallback onSuccess;
  final void Function(String message) onError;

  const CloudQrLoginPanel({
    super.key,
    required this.isTv,
    required this.onSuccess,
    required this.onError,
  });

  @override
  State<CloudQrLoginPanel> createState() => _CloudQrLoginPanelState();
}

class _CloudQrLoginPanelState extends State<CloudQrLoginPanel> {
  QrCreateResult? _session;
  String _status = 'LOADING';
  int _remaining = 180;
  Timer? _pollTimer;
  bool _exchanging = false;

  @override
  void initState() {
    super.initState();
    _initSession();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<void> _initSession() async {
    _pollTimer?.cancel();
    setState(() {
      _status = 'LOADING';
      _exchanging = false;
    });
    try {
      final auth = CloudAuthService.instance;
      final created = await CloudAuthQrHelper.createQrSession(
        dio: auth.dio,
        serverBaseUrl: auth.serverBaseUrl,
        isTv: widget.isTv,
      );
      if (!mounted) return;
      setState(() {
        _session = created;
        _remaining = created.expiresIn;
        _status = 'PENDING';
      });
      _startPolling(created.ticket);
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = 'ERROR');
      widget.onError(CloudAuthQrHelper.formatError(e, fallback: '生成二维码失败'));
    }
  }

  void _startPolling(String ticket) {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
      if (!mounted || _exchanging) return;
      try {
        final auth = CloudAuthService.instance;
        final res = await CloudAuthQrHelper.pollQrStatus(
          dio: auth.dio,
          serverBaseUrl: auth.serverBaseUrl,
          ticket: ticket,
        );
        if (!mounted) return;
        setState(() => _remaining = res.expiresIn);
        if (res.status == 'CONFIRMED' && (res.exchangeCode?.isNotEmpty ?? false)) {
          _pollTimer?.cancel();
          await _completeExchange(ticket, res.exchangeCode!);
          return;
        }
        if (res.status == 'SCANNED' || res.status == 'EXPIRED' || res.status == 'CANCELLED') {
          setState(() => _status = res.status);
          if (res.status == 'EXPIRED' || res.status == 'CANCELLED') _pollTimer?.cancel();
        }
      } catch (_) {}
    });
  }

  Future<void> _completeExchange(String ticket, String exchangeCode) async {
    if (_exchanging) return;
    setState(() {
      _exchanging = true;
      _status = 'CONFIRMED';
    });
    try {
      final auth = CloudAuthService.instance;
      final data = await CloudAuthQrHelper.exchangeQrTokens(
        dio: auth.dio,
        serverBaseUrl: auth.serverBaseUrl,
        ticket: ticket,
        exchangeCode: exchangeCode,
        isTv: widget.isTv,
      );
      final ok = await CloudAuthQrHelper.applyQrTokens(auth, data);
      if (!mounted) return;
      if (ok) {
        widget.onSuccess();
      } else {
        setState(() {
          _status = 'ERROR';
          _exchanging = false;
        });
        widget.onError(auth.lastError ?? '扫码登录失败');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _status = 'ERROR';
        _exchanging = false;
      });
      widget.onError(CloudAuthQrHelper.formatError(e, fallback: '扫码换票登录失败'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final qrSize = widget.isTv ? 220.0 : 188.0;
    final isTerminal = _status == 'EXPIRED' || _status == 'CANCELLED' || _status == 'ERROR';

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: qrSize + 24,
          height: qrSize + 24,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: theme.dividerColor.withOpacity(0.4)),
          ),
          alignment: Alignment.center,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (_session != null && _session!.qrContent.isNotEmpty)
                QrImageView(
                  data: _session!.qrContent,
                  size: qrSize,
                  backgroundColor: Colors.white,
                )
              else
                const CircularProgressIndicator(),
              if (_status == 'SCANNED' || _status == 'CONFIRMED' || isTerminal)
                Container(
                  width: qrSize + 24,
                  height: qrSize + 24,
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.76),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        _status == 'CONFIRMED'
                            ? Icons.check_circle_outline
                            : (_status == 'SCANNED' ? Icons.phone_android : Icons.refresh),
                        color: Colors.white,
                        size: 36,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        _status == 'SCANNED'
                            ? '已扫码，请在手机端确认'
                            : (_status == 'CONFIRMED'
                                ? '已确认，正在登录...'
                                : (_status == 'CANCELLED' ? '手机端已取消授权' : '二维码已失效')),
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (_session != null && !isTerminal)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.5),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              '配对码：${_session!.pairCode}',
              style: TextStyle(
                fontSize: widget.isTv ? 18 : 15,
                fontWeight: FontWeight.bold,
                letterSpacing: 3,
              ),
            ),
          ),
        const SizedBox(height: 8),
        Text(
          widget.isTv
              ? '使用已登录手机端「扫一扫」或输入配对码即可免密登录${_status == 'PENDING' ? '（${_remaining}s）' : ''}'
              : '请使用已登录的手机端扫码或输入配对码确认${_status == 'PENDING' ? '（${_remaining}s）' : ''}',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: widget.isTv ? 14 : 12, color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 12),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 10,
          runSpacing: 8,
          children: [
            FilledButton.tonalIcon(
              autofocus: widget.isTv,
              onPressed: _initSession,
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('刷新二维码'),
            ),
            if (!widget.isTv && !kIsWeb && (Platform.isAndroid || Platform.isIOS))
              OutlinedButton.icon(
                onPressed: () async {
                  final loggedIn = await Navigator.of(context).push<bool>(
                    MaterialPageRoute(builder: (_) => const CloudQrClaimScannerPage()),
                  );
                  if (loggedIn == true && mounted) {
                    widget.onSuccess();
                  }
                },
                icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
                label: const Text('扫已登录端二维码登录'),
              ),
          ],
        ),
      ],
    );
  }
}
