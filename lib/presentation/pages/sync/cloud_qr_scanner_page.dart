import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../../../core/auth/cloud_auth_qr_helper.dart';
import '../../../core/auth/cloud_auth_service.dart';
import 'cloud_qr_grant_panel.dart';

/// 跨端扫码授权页：无摄像头桌面端直接出示反向授权二维码（回调确认免填配对码），移动端支持扫一扫与出示双模式
class CloudQrScannerPage extends StatefulWidget {
  final Widget? grantPanelOverride;

  const CloudQrScannerPage({super.key, this.grantPanelOverride});

  @override
  State<CloudQrScannerPage> createState() => _CloudQrScannerPageState();
}

class _CloudQrScannerPageState extends State<CloudQrScannerPage> {
  final _pairCodeCtrl = TextEditingController();
  bool _processing = false;
  bool _showGrantQrOnMobile = false;

  bool get _supportsCamera => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  @override
  void dispose() {
    _pairCodeCtrl.dispose();
    super.dispose();
  }

  void _showTip(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: isError ? Colors.red : Colors.green),
    );
  }

  Future<void> _handleInput(String raw) async {
    if (_processing) return;
    final parsed = CloudAuthQrHelper.parseQrInput(raw);
    if (parsed.ticket == null && parsed.pairCode == null) {
      _showTip('未能识别有效的 DeepCloud 登录二维码或 6 位配对码', isError: true);
      return;
    }
    setState(() => _processing = true);
    try {
      final auth = CloudAuthService.instance;
      final info = await CloudAuthQrHelper.scanQrCode(
        auth: auth,
        ticket: parsed.ticket,
        pairCode: parsed.pairCode,
      );
      if (!mounted) return;
      final approved = await _showConfirmDialog(info);
      if (!mounted) return;
      if (approved == true) {
        await CloudAuthQrHelper.confirmQrLogin(
          auth: auth,
          ticket: info.ticket,
          replaceConfirmed: true,
        );
        if (!mounted) return;
        _showTip('已授权「${info.deviceName}」登录');
        Navigator.of(context).pop(true);
      } else {
        await CloudAuthQrHelper.cancelQrLogin(auth: auth, ticket: info.ticket);
      }
    } catch (e) {
      _showTip(CloudAuthQrHelper.formatError(e, fallback: '扫码处理失败'), isError: true);
    } finally {
      if (mounted) setState(() => _processing = false);
    }
  }

  Future<bool?> _showConfirmDialog(QrScanInfo info) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('确认授权设备登录'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('设备类型：${info.deviceType}'),
            const SizedBox(height: 4),
            Text('设备名称：${info.deviceName}'),
            const SizedBox(height: 4),
            Text('来源 IP：${info.clientIp}'),
            if (info.slotOccupied) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.orange.withOpacity(0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '注意：同类型设备「${info.occupiedDeviceName ?? info.deviceType}」当前在线，确认登录将使其下线。',
                  style: const TextStyle(fontSize: 12, color: Colors.orange),
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消授权')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('确认登录')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final grantPanel = widget.grantPanelOverride ?? const CloudQrGrantPanel();
    return Scaffold(
      appBar: AppBar(title: const Text('扫码授权登录')),
      body: Column(
        children: [
          if (_supportsCamera) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
              child: SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, label: Text('扫一扫授权'), icon: Icon(Icons.qr_code_scanner_rounded, size: 16)),
                  ButtonSegment(value: true, label: Text('出示授权码'), icon: Icon(Icons.qr_code_2_rounded, size: 16)),
                ],
                selected: {_showGrantQrOnMobile},
                onSelectionChanged: (v) => setState(() => _showGrantQrOnMobile = v.first),
              ),
            ),
            if (_showGrantQrOnMobile)
              Expanded(child: grantPanel)
            else
              Expanded(
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    MobileScanner(
                      onDetect: (capture) {
                        final code = capture.barcodes.firstOrNull?.rawValue;
                        if (code != null && code.isNotEmpty) {
                          _handleInput(code);
                        }
                      },
                    ),
                    Container(
                      width: 220,
                      height: 220,
                      decoration: BoxDecoration(
                        border: Border.all(color: Theme.of(context).colorScheme.primary, width: 2.5),
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                  ],
                ),
              ),
          ] else
            Expanded(child: grantPanel),
          if (!_supportsCamera || !_showGrantQrOnMobile)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _pairCodeCtrl,
                      maxLength: 6,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: '电视等无摄像头端兜底：输入 6 位配对码',
                        counterText: '',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton(
                    onPressed: _processing ? null : () => _handleInput(_pairCodeCtrl.text),
                    child: _processing
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Text('配对授权'),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
