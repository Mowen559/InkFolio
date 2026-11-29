import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../../core/network/http_client.dart';
import '../../core/toolkits/netdisk_account_store.dart';
import 'netdisk_qr_login_panel.dart';

/// 夸克 / UC / 百度 / 阿里云盘本机扫码登录与凭据托管弹窗
class NetdiskAccountLoginSheet {
  NetdiskAccountLoginSheet._();

  static Future<bool> show(
    BuildContext context, {
    required String provider,
  }) async {
    final meta = NetdiskAccountStore.metaOf(provider);
    final current = await NetdiskAccountStore.getAccount(provider);
    if (!context.mounted) return false;

    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            const Icon(Icons.cloud_queue_rounded, size: 22),
            const SizedBox(width: 8),
            Text(meta.title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          ],
        ),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                current.isLoggedIn
                    ? '当前状态：${current.statusText}\n凭据摘要：${current.maskedPreview}'
                    : '当前状态：未登录\n登录后可用于播放 TVBox 站点的${meta.title}分享线路。',
                style: const TextStyle(fontSize: 13.5, height: 1.45),
              ),
              const SizedBox(height: 10),
              Text(
                '登录凭据仅加密/隔离保存在本机，绝不上传云端。',
                style: TextStyle(fontSize: 12, color: Theme.of(ctx).hintColor),
              ),
            ],
          ),
        ),
        actions: [
          if (current.isLoggedIn)
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('logout'),
              child: Text('退出登录', style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
            ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('paste'),
            child: Text(meta.provider == 'alipan' ? '手动粘贴 Token' : '手动粘贴 Cookie'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('webview'),
            child: const Text('网页登录'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.of(ctx).pop('qr'),
            icon: const Icon(Icons.qr_code_scanner_rounded, size: 17),
            label: Text(current.isLoggedIn ? '重新扫码登录' : '扫码登录'),
          ),
        ],
      ),
    );

    if (!context.mounted || action == null) return false;
    if (action == 'logout') {
      await NetdiskAccountStore.clearAccount(provider);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已退出 ${meta.title} 并清除本机凭据')),
        );
      }
      return true;
    }
    if (action == 'qr') {
      return NetdiskQrLoginPanel.show(context, meta: meta);
    }
    if (action == 'paste') {
      return _showCookieInputDialog(context, meta, initialCookie: current.cookie);
    }
    if (action == 'webview') {
      return _showWebLoginModal(context, meta);
    }
    return false;
  }

  static Future<bool> _showCookieInputDialog(
    BuildContext context,
    NetdiskProviderMeta meta, {
    String initialCookie = '',
  }) async {
    final cookieCtrl = TextEditingController(text: initialCookie);
    final nameCtrl = TextEditingController();
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text('配置 ${meta.title} Cookie'),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(
                  labelText: '备注昵称（可选）',
                  hintText: '例如：主力账号',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: cookieCtrl,
                maxLines: 4,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: '${meta.title} Cookie',
                  hintText: '粘贴完整 Cookie 字符串（如 ${meta.authCookieKeys.join('=...; ')}=...）',
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(
            onPressed: () async {
              final raw = cookieCtrl.text.trim();
              if (raw.isEmpty) return;
              await NetdiskAccountStore.saveAccount(
                meta.provider,
                raw,
                accountName: nameCtrl.text.trim(),
              );
              if (ctx.mounted) Navigator.of(ctx).pop(true);
            },
            child: const Text('保存至本机'),
          ),
        ],
      ),
    );
    cookieCtrl.dispose();
    nameCtrl.dispose();
    if (saved == true && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已保存 ${meta.title} 本机凭据')),
      );
    }
    return saved == true;
  }

  static Future<bool> _showWebLoginModal(
    BuildContext context,
    NetdiskProviderMeta meta,
  ) async {
    InAppWebViewController? controller;
    Timer? pollTimer;
    var done = false;

    Future<void> captureAndSave(BuildContext modalCtx, {bool silentIfMissing = false}) async {
      if (done) return;
      try {
        final cm = CookieManager.instance();
        final cookies = await cm.getCookies(url: WebUri(meta.loginUrl));
        final cookieStr = cookies
            .where((c) => c.name.isNotEmpty)
            .map((c) => '${c.name}=${c.value}')
            .join('; ');
        final hasAuth = meta.authCookieKeys.any((k) => cookieStr.contains('$k='));
        if (hasAuth || (!silentIfMissing && cookieStr.isNotEmpty)) {
          done = true;
          pollTimer?.cancel();
          await NetdiskAccountStore.saveAccount(meta.provider, cookieStr);
          if (modalCtx.mounted && Navigator.of(modalCtx).canPop()) {
            Navigator.of(modalCtx).pop(true);
          }
          return;
        }
        if (!silentIfMissing && modalCtx.mounted) {
          ScaffoldMessenger.of(modalCtx).showSnackBar(
            const SnackBar(content: Text('暂未检测到完整登录 Cookie，请先完成登录后再试')),
          );
        }
      } catch (e) {
        if (!silentIfMissing && modalCtx.mounted) {
          ScaffoldMessenger.of(modalCtx).showSnackBar(
            SnackBar(content: Text('提取 Cookie 失败，可切换手动粘贴：$e')),
          );
        }
      }
    }

    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      enableDrag: false,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (modalCtx) => SizedBox(
        height: MediaQuery.of(modalCtx).size.height * 0.85,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${meta.title} 登录（仅保存本机）',
                      style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
                    ),
                  ),
                  TextButton(
                    onPressed: () => captureAndSave(modalCtx),
                    child: const Text('我已登录，提取凭据'),
                  ),
                  IconButton(
                    icon: const Icon(Icons.refresh_rounded, size: 20),
                    onPressed: () => controller?.reload(),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: () {
                      pollTimer?.cancel();
                      Navigator.of(modalCtx).pop(false);
                    },
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: InAppWebView(
                initialUrlRequest: URLRequest(url: WebUri(meta.loginUrl)),
                initialSettings: InAppWebViewSettings(
                  userAgent: AppHttpClient.defaultUa,
                  javaScriptEnabled: true,
                ),
                onWebViewCreated: (c) {
                  controller = c;
                  pollTimer?.cancel();
                  pollTimer = Timer.periodic(
                    const Duration(milliseconds: 1400),
                    (_) => captureAndSave(modalCtx, silentIfMissing: true),
                  );
                },
                onLoadStop: (_, __) => captureAndSave(modalCtx, silentIfMissing: true),
              ),
            ),
          ],
        ),
      ),
    );
    pollTimer?.cancel();
    if (ok == true && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${meta.title} 登录成功，凭据已保存至本机')),
      );
    }
    return ok == true;
  }
}
