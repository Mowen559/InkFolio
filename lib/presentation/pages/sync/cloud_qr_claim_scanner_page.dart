import 'dart:async';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../../../core/auth/cloud_auth_qr_grant_helper.dart';
import '../../../core/auth/cloud_auth_qr_helper.dart';
import '../../../core/auth/cloud_auth_service.dart';

/// 未登录移动端扫一扫已登录端二维码，经回调确认后自动换票登录页面
class CloudQrClaimScannerPage extends StatefulWidget {
  const CloudQrClaimScannerPage({super.key});

  @override
  State<CloudQrClaimScannerPage> createState() => _CloudQrClaimScannerPageState();
}

class _CloudQrClaimScannerPageState extends State<CloudQrClaimScannerPage> {
  String _stage = 'SCANNING'; // SCANNING | WAITING_CONFIRM | EXCHANGING | ERROR
  String _statusText = '请对准已登录桌面端显示的授权二维码';
  String? _ticket;
  String? _claimSecret;
  Timer? _pollTimer;
  bool _handlingScan = false;

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<void> _onDetect(String raw) async {
    if (_handlingScan || _stage != 'SCANNING') return;
    final grantTicket = CloudAuthQrGrantHelper.parseGrantTicket(raw);
    if (grantTicket == null) return;

    _handlingScan = true;
    setState(() {
      _stage = 'WAITING_CONFIRM';
      _statusText = '已识别授权二维码，正在向已登录端发送回调...';
    });

    try {
      final auth = CloudAuthService.instance;
      final claim = await CloudAuthQrGrantHelper.claimGrant(
        dio: auth.dio,
        serverBaseUrl: auth.serverBaseUrl,
        ticket: grantTicket,
      );
      if (!mounted) return;
      _ticket = claim.ticket;
      _claimSecret = claim.claimSecret;

      if (claim.status == 'CONFIRMED' && (claim.exchangeCode?.isNotEmpty ?? false)) {
        await _completeExchange(claim.ticket, claim.exchangeCode!);
        return;
      }

      setState(() {
        _statusText = '已向「${claim.sponsorUsername}」发送回调请求，请在对方屏幕点击「确认授权登录」...';
      });
      _startPoll();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _stage = 'ERROR';
        _statusText = CloudAuthQrHelper.formatError(e, fallback: '扫码触发授权回调失败');
      });
    } finally {
      _handlingScan = false;
    }
  }

  void _startPoll() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(milliseconds: 1500), (_) async {
      final ticket = _ticket;
      final secret = _claimSecret;
      if (!mounted || ticket == null || secret == null || _stage != 'WAITING_CONFIRM') return;
      try {
        final auth = CloudAuthService.instance;
        final res = await CloudAuthQrGrantHelper.pollClaimantStatus(
          dio: auth.dio,
          serverBaseUrl: auth.serverBaseUrl,
          ticket: ticket,
          claimSecret: secret,
        );
        if (!mounted) return;
        if (res.status == 'CONFIRMED' && (res.exchangeCode?.isNotEmpty ?? false)) {
          _pollTimer?.cancel();
          await _completeExchange(ticket, res.exchangeCode!);
          return;
        }
        if (res.status == 'CANCELLED' || res.status == 'EXPIRED') {
          _pollTimer?.cancel();
          setState(() {
            _stage = 'ERROR';
            _statusText = res.status == 'CANCELLED' ? '已登录端拒绝了本次授权请求' : '授权二维码已过期，请刷新后重扫';
          });
        }
      } catch (_) {}
    });
  }

  Future<void> _completeExchange(String ticket, String exchangeCode) async {
    if (!mounted) return;
    setState(() {
      _stage = 'EXCHANGING';
      _statusText = '对方已确认授权，正在签发当前设备安全令牌...';
    });
    try {
      final auth = CloudAuthService.instance;
      final data = await CloudAuthQrGrantHelper.exchangeGrantTokens(
        dio: auth.dio,
        serverBaseUrl: auth.serverBaseUrl,
        ticket: ticket,
        exchangeCode: exchangeCode,
      );
      final ok = await CloudAuthQrHelper.applyQrTokens(auth, data);
      if (!mounted) return;
      if (ok) {
        Navigator.of(context).pop(true);
      } else {
        setState(() {
          _stage = 'ERROR';
          _statusText = auth.lastError ?? '领票登录失败';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _stage = 'ERROR';
        _statusText = CloudAuthQrHelper.formatError(e, fallback: '换票登录失败');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('扫授权端二维码登录')),
      body: _stage == 'SCANNING'
          ? Stack(
              alignment: Alignment.center,
              children: [
                MobileScanner(
                  onDetect: (capture) {
                    final raw = capture.barcodes.firstOrNull?.rawValue;
                    if (raw != null && raw.isNotEmpty) {
                      _onDetect(raw);
                    }
                  },
                ),
                Container(
                  width: 224,
                  height: 224,
                  decoration: BoxDecoration(
                    border: Border.all(color: theme.colorScheme.primary, width: 2.5),
                    borderRadius: BorderRadius.circular(18),
                  ),
                ),
                Positioned(
                  bottom: 36,
                  left: 24,
                  right: 24,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.black.withOpacity(0.68),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      _statusText,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                    ),
                  ),
                ),
              ],
            )
          : Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_stage == 'ERROR')
                      Icon(Icons.error_outline_rounded, size: 52, color: theme.colorScheme.error)
                    else
                      const SizedBox(width: 44, height: 44, child: CircularProgressIndicator()),
                    const SizedBox(height: 18),
                    Text(_statusText, textAlign: TextAlign.center, style: const TextStyle(fontSize: 14.5)),
                    if (_stage == 'ERROR') ...[
                      const SizedBox(height: 20),
                      FilledButton.icon(
                        onPressed: () => setState(() {
                          _stage = 'SCANNING';
                          _statusText = '请对准已登录桌面端显示的授权二维码';
                        }),
                        icon: const Icon(Icons.qr_code_scanner_rounded),
                        label: const Text('重新扫码'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
    );
  }
}
