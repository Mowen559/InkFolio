import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../../core/network/http_client.dart';

/// 纯白盒参数化网页凭据拾取弹窗（零预置业务域名与解析规则，由工具包通过 DSL 动作传入参数）
class DslWebCredentialModal {
  DslWebCredentialModal._();

  @visibleForTesting
  static Future<Map<String, dynamic>?> Function(Map<String, dynamic> params)? debugCaptureOverride;

  static Map<String, String> parseCookieString(String raw) {
    final jar = <String, String>{};
    for (final part in raw.split(';')) {
      final idx = part.indexOf('=');
      if (idx <= 0) continue;
      final k = part.substring(0, idx).trim();
      final v = part.substring(idx + 1).trim();
      if (k.isNotEmpty) jar[k] = v;
    }
    return jar;
  }

  static Future<Map<String, dynamic>?> capture(
    BuildContext? context, {
    required String url,
    String title = '网页授权登录',
    List<String> matchCookieKeys = const [],
    String storageExtractJs = '',
    bool requireMatch = true,
  }) async {
    final override = debugCaptureOverride;
    if (override != null) {
      return override({
        'url': url,
        'title': title,
        'matchCookieKeys': matchCookieKeys,
        'storageExtractJs': storageExtractJs,
      });
    }
    if (context == null || !context.mounted || url.trim().isEmpty) return null;

    InAppWebViewController? controller;
    Timer? pollTimer;
    var done = false;

    Future<void> tryCapture(BuildContext modalCtx, {bool manual = false}) async {
      if (done) return;
      try {
        final cm = CookieManager.instance();
        final activeUrl = await controller?.getUrl();
        final jar = <String, String>{};
        for (final uri in [WebUri(url), if (activeUrl != null) activeUrl]) {
          final cookies = await cm.getCookies(url: uri);
          for (final c in cookies) {
            if (c.name.isNotEmpty) jar[c.name] = c.value;
          }
        }
        final cookieStr = jar.entries.map((e) => '${e.key}=${e.value}').join('; ');
        var credential = cookieStr;
        var accountName = '';
        var matched = matchCookieKeys.isEmpty
            ? cookieStr.isNotEmpty
            : matchCookieKeys.any((k) => (jar[k]?.isNotEmpty ?? false));

        if (controller != null && storageExtractJs.trim().isNotEmpty && (!matched || manual)) {
          try {
            final jsOut = await controller!.evaluateJavascript(source: storageExtractJs);
            final txt = jsOut?.toString().trim() ?? '';
            if (txt.isNotEmpty && txt != 'null') {
              try {
                final parsed = jsonDecode(txt);
                if (parsed is Map) {
                  final cred = '${parsed['credential'] ?? parsed['token'] ?? parsed['cookie'] ?? ''}'.trim();
                  accountName = '${parsed['accountName'] ?? parsed['nickName'] ?? ''}'.trim();
                  if (cred.isNotEmpty) {
                    credential = cred;
                    matched = true;
                  }
                } else {
                  credential = txt;
                  matched = true;
                }
              } catch (_) {
                credential = txt;
                matched = true;
              }
            }
          } catch (_) {}
        }

        if (matched || (manual && !requireMatch && credential.isNotEmpty)) {
          done = true;
          pollTimer?.cancel();
          final payload = <String, dynamic>{
            'url': activeUrl?.toString() ?? url,
            'cookie': cookieStr,
            'cookies': jar,
            'credential': credential,
            'accountName': accountName,
          };
          if (modalCtx.mounted && Navigator.of(modalCtx).canPop()) {
            Navigator.of(modalCtx).pop(payload);
          }
          return;
        }
        if (manual && modalCtx.mounted) {
          ScaffoldMessenger.of(modalCtx).showSnackBar(
            const SnackBar(content: Text('暂未检测到匹配登录凭据，请完成登录后再试')),
          );
        }
      } catch (e) {
        if (manual && modalCtx.mounted) {
          ScaffoldMessenger.of(modalCtx).showSnackBar(SnackBar(content: Text('提取凭据失败：$e')));
        }
      }
    }

    final captured = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      enableDrag: false,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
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
                      title,
                      style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  TextButton(
                    onPressed: () => tryCapture(modalCtx, manual: true),
                    child: const Text('提取凭据'),
                  ),
                  IconButton(
                    icon: const Icon(Icons.refresh_rounded, size: 20),
                    onPressed: () => controller?.reload(),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: () {
                      pollTimer?.cancel();
                      Navigator.of(modalCtx).pop();
                    },
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: InAppWebView(
                initialUrlRequest: URLRequest(url: WebUri(url)),
                initialSettings: InAppWebViewSettings(
                  userAgent: AppHttpClient.defaultUa,
                  javaScriptEnabled: true,
                ),
                onWebViewCreated: (c) {
                  controller = c;
                  pollTimer?.cancel();
                  pollTimer = Timer.periodic(const Duration(milliseconds: 1400), (_) => tryCapture(modalCtx));
                },
                onLoadStop: (_, __) => tryCapture(modalCtx),
              ),
            ),
          ],
        ),
      ),
    );
    pollTimer?.cancel();
    return captured;
  }
}
