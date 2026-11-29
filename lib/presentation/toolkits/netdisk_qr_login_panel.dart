import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../../core/toolkits/netdisk_account_store.dart';
import '../../core/toolkits/netdisk_qr_login_service.dart';

/// 四网盘通用二维码扫码登录弹窗组件
class NetdiskQrLoginPanel extends StatefulWidget {
  final NetdiskProviderMeta meta;

  const NetdiskQrLoginPanel({super.key, required this.meta});

  static Future<bool> show(
    BuildContext context, {
    required NetdiskProviderMeta meta,
  }) async {
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (_) => NetdiskQrLoginPanel(meta: meta),
    );
    return ok == true;
  }

  @override
  State<NetdiskQrLoginPanel> createState() => _NetdiskQrLoginPanelState();
}

class _NetdiskQrLoginPanelState extends State<NetdiskQrLoginPanel> {
  CancelToken? _cancelToken;
  NetdiskQrSession? _session;
  NetdiskQrState _state = NetdiskQrState.waiting;
  String _statusText = '正在生成二维码...';
  bool _loading = true;
  bool _polling = false;

  @override
  void initState() {
    super.initState();
    _initSession();
  }

  @override
  void dispose() {
    _cancelToken?.cancel('disposed');
    super.dispose();
  }

  Future<void> _initSession() async {
    _cancelToken?.cancel('refresh');
    final token = CancelToken();
    _cancelToken = token;
    if (!mounted) return;
    setState(() {
      _loading = true;
      _session = null;
      _state = NetdiskQrState.waiting;
      _statusText = '正在生成二维码...';
    });
    try {
      final session = await NetdiskQrLoginService.createSession(
        widget.meta.provider,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _session = session;
        _loading = false;
        _statusText = '等待扫码...';
      });
      unawaited(_pollLoop(session, token));
    } catch (e) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _loading = false;
        _state = NetdiskQrState.error;
        _statusText = '获取二维码失败，请点击重试';
      });
    }
  }

  Future<void> _pollLoop(NetdiskQrSession session, CancelToken token) async {
    if (_polling) return;
    _polling = true;
    try {
      while (mounted && !token.isCancelled) {
        await Future<void>.delayed(const Duration(seconds: 2));
        if (!mounted || token.isCancelled) break;
        final res = await NetdiskQrLoginService.pollSession(session, cancelToken: token);
        if (!mounted || token.isCancelled) break;

        if (res.state == NetdiskQrState.confirmed && res.credential.isNotEmpty) {
          await NetdiskAccountStore.saveAccount(
            widget.meta.provider,
            res.credential,
            accountName: res.accountName,
          );
          if (!mounted) break;
          setState(() {
            _state = NetdiskQrState.confirmed;
            _statusText = '登录成功';
          });
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('已扫码登录 ${widget.meta.title}')),
          );
          Navigator.of(context).pop(true);
          break;
        }

        if (res.state == NetdiskQrState.expired || res.state == NetdiskQrState.error) {
          setState(() {
            _state = res.state;
            _statusText = res.message.isNotEmpty ? res.message : '二维码已失效，请刷新';
          });
          break;
        }

        if (res.state == NetdiskQrState.scanned) {
          setState(() {
            _state = NetdiskQrState.scanned;
            _statusText = res.message.isNotEmpty ? res.message : '已扫码，请在手机端确认';
          });
        }
      }
    } catch (_) {
      if (mounted && !token.isCancelled) {
        setState(() {
          _state = NetdiskQrState.error;
          _statusText = '网络异常，请刷新二维码';
        });
      }
    } finally {
      _polling = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasMask = _state == NetdiskQrState.scanned ||
        _state == NetdiskQrState.confirmed ||
        _state == NetdiskQrState.expired ||
        _state == NetdiskQrState.error;

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      title: Row(
        children: [
          const Icon(Icons.qr_code_scanner_rounded, size: 22),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${widget.meta.title} · 扫码登录',
              style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700),
            ),
          ),
          IconButton(
            onPressed: _initSession,
            tooltip: '刷新二维码',
            icon: const Icon(Icons.refresh_rounded, size: 20),
          ),
        ],
      ),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GestureDetector(
              onTap: (_state == NetdiskQrState.expired || _state == NetdiskQrState.error) ? _initSession : null,
              child: Container(
                width: 208,
                height: 208,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: theme.dividerColor.withOpacity(0.45)),
                ),
                alignment: Alignment.center,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    if (_loading)
                      const CircularProgressIndicator()
                    else if (_session != null && _session!.qrText.isNotEmpty)
                      QrImageView(
                        data: _session!.qrText,
                        size: 184,
                        backgroundColor: Colors.white,
                      )
                    else if (_session != null && _session!.qrImageUrl.isNotEmpty)
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.network(
                          _session!.qrImageUrl,
                          width: 184,
                          height: 184,
                          fit: BoxFit.contain,
                          errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined, size: 42),
                        ),
                      )
                    else
                      const Icon(Icons.qr_code_2_rounded, size: 64, color: Colors.black38),
                    if (hasMask)
                      Container(
                        width: 208,
                        height: 208,
                        decoration: BoxDecoration(
                          color: Colors.black.withOpacity(0.75),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              _state == NetdiskQrState.confirmed
                                  ? Icons.check_circle_outline
                                  : (_state == NetdiskQrState.scanned ? Icons.phone_android_rounded : Icons.refresh_rounded),
                              color: Colors.white,
                              size: 36,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              _statusText,
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              NetdiskQrLoginService.scanGuideText(widget.meta.provider),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Text(
              _statusText,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: theme.hintColor),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _initSession, child: const Text('刷新二维码')),
        TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('取消')),
      ],
    );
  }
}
