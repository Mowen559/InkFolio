import 'dart:async';

/// URL 规范化结果：屏蔽不安全协议，合法补全 http/https 或按规则搜索模板构造
class DslNormalizedUrlResult {
  final String? url;
  final bool blocked;
  final String? reason;

  const DslNormalizedUrlResult({this.url, this.blocked = false, this.reason});
}

/// 解析与规范化 DSL WebEmbed URL（零内置商业搜索域名，未带协议且无搜索模板时仅补全标准域名/本地主机）
DslNormalizedUrlResult normalizeDslWebUrl(String raw, {String? searchTemplate}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    return const DslNormalizedUrlResult(url: '', blocked: false);
  }
  final lower = trimmed.toLowerCase();
  const dangerousPrefixes = ['javascript:', 'vbscript:', 'file:', 'data:text/html'];
  for (final prefix in dangerousPrefixes) {
    if (lower.startsWith(prefix)) {
      return DslNormalizedUrlResult(blocked: true, reason: '已拦截不安全协议: $prefix');
    }
  }
  if (lower == 'about:blank' || lower.startsWith('http://') || lower.startsWith('https://')) {
    return DslNormalizedUrlResult(url: trimmed);
  }
  if (trimmed.startsWith('//')) {
    return DslNormalizedUrlResult(url: 'https:$trimmed');
  }
  if (!trimmed.contains(RegExp(r'\s'))) {
    if (RegExp(r'^(localhost|127\.0\.0\.1|192\.168\.\d+\.\d+|10\.\d+\.\d+\.\d+)(:\d+)?(/.*)?$', caseSensitive: false)
        .hasMatch(trimmed)) {
      return DslNormalizedUrlResult(url: 'http://$trimmed');
    }
    if (RegExp(r'^([a-zA-Z0-9-]+\.)+[a-zA-Z]{2,}(:\d+)?(/.*)?$').hasMatch(trimmed)) {
      return DslNormalizedUrlResult(url: 'https://$trimmed');
    }
  }
  final tpl = searchTemplate?.trim() ?? '';
  if (tpl.isNotEmpty) {
    final tplLower = tpl.toLowerCase();
    if (!tplLower.startsWith('http://') && !tplLower.startsWith('https://')) {
      return const DslNormalizedUrlResult(blocked: true, reason: '搜索模板仅支持 http/https 协议');
    }
    final encoded = Uri.encodeComponent(trimmed);
    final expanded = tpl.contains('{query}')
        ? tpl.replaceAll('{query}', encoded)
        : (tpl.contains('%s') ? tpl.replaceAll('%s', encoded) : '$tpl$encoded');
    return DslNormalizedUrlResult(url: expanded);
  }
  return const DslNormalizedUrlResult(blocked: false, reason: '非完整网址且未配置 searchTemplate');
}

/// WebEmbed 原生控制器抽象接口（方便真机 WebView 与无头测试替身统一驱动）
abstract class DslWebEmbedHandle {
  Future<void> loadUrl(String url, {Map<String, String>? headers});
  Future<void> goBack();
  Future<void> goForward();
  Future<void> reload();
  Future<void> stopLoading();
  Future<void> setUa(String ua);
  Future<void> setMuted(bool muted) async {}
  Future<void> clearSiteData({String? url}) async {}
  Future<void> syncCookie({String? url}) async {}
  Future<void> openMedia({
    required String url,
    Map<String, String> headers = const {},
    String title = '',
  }) async {}
  Future<void> closeTab({String? tabId}) async {}
}

/// 隔离于单个 DSL 页面实例的 WebEmbed 控制器注册表
class DslWebEmbedRegistry {
  static const int _maxPendingPerTarget = 16;
  static const Duration _pendingTtl = Duration(seconds: 2);

  final Map<String, DslWebEmbedHandle> _handles = {};
  final Map<String, List<({DateTime at, Map<String, dynamic> act})>> _pending = {};

  void register(String targetId, DslWebEmbedHandle handle) {
    final key = targetId.trim();
    if (key.isEmpty) return;
    _handles[key] = handle;
    final queued = _pending.remove(key);
    if (queued != null && queued.isNotEmpty) {
      final now = DateTime.now();
      for (final item in queued) {
        if (now.difference(item.at) <= _pendingTtl) {
          unawaited(dispatchCommand(item.act));
        }
      }
    }
  }

  void unregister(String targetId, DslWebEmbedHandle handle) {
    final key = targetId.trim();
    if (key.isEmpty) return;
    if (identical(_handles[key], handle)) {
      _handles.remove(key);
    }
  }

  DslWebEmbedHandle? resolve(String targetId) => _handles[targetId.trim()];

  bool get isEmpty => _handles.isEmpty;

  Future<({bool ok, String? error})> dispatchCommand(Map<String, dynamic> act) async {
    final target = (act['target'] ?? act['targetId'])?.toString().trim() ?? '';
    if (target.isEmpty) {
      return (ok: false, error: 'webCommand 缺少目标组件 target ID');
    }
    final tabId = act['tabId']?.toString().trim() ?? '';
    final slotKey = tabId.isNotEmpty ? '$target::$tabId' : target;
    final handle = (tabId.isNotEmpty ? _handles[slotKey] : null) ?? _handles[target];
    if (handle == null) {
      final cmd = act['command']?.toString().trim() ?? '';
      if (cmd == 'closeTab') {
        return (ok: true, error: null);
      }
      if (const {'loadUrl', 'setUa', 'setMuted', 'reload'}.contains(cmd)) {
        final queue = _pending.putIfAbsent(slotKey, () => []);
        final now = DateTime.now();
        queue.removeWhere((item) => now.difference(item.at) > _pendingTtl);
        if (queue.length >= _maxPendingPerTarget) queue.removeAt(0);
        queue.add((at: now, act: Map<String, dynamic>.from(act)));
        return (ok: true, error: null);
      }
      return (ok: false, error: '未找到存活的 WebEmbed 实例: $target');
    }
    final command = act['command']?.toString().trim() ?? '';
    switch (command) {
      case 'loadUrl':
        final rawUrl = act['url']?.toString() ?? '';
        final normalized = normalizeDslWebUrl(rawUrl, searchTemplate: act['searchTemplate']?.toString());
        if (normalized.blocked || normalized.url == null || normalized.url!.isEmpty) {
          return (ok: false, error: normalized.reason ?? '目标地址无效');
        }
        final headers = _coerceHeaders(act['headers']);
        await handle.loadUrl(normalized.url!, headers: headers.isEmpty ? null : headers);
        return (ok: true, error: null);
      case 'goBack':
        await handle.goBack();
        return (ok: true, error: null);
      case 'goForward':
        await handle.goForward();
        return (ok: true, error: null);
      case 'reload':
        await handle.reload();
        return (ok: true, error: null);
      case 'stop':
        await handle.stopLoading();
        return (ok: true, error: null);
      case 'setUa':
        final ua = act['ua']?.toString().trim() ?? 'desktop';
        await handle.setUa(ua.isEmpty ? 'desktop' : ua);
        return (ok: true, error: null);
      case 'openMedia':
        final normalizedMedia = normalizeDslWebUrl(act['url']?.toString() ?? '');
        if (normalizedMedia.blocked || normalizedMedia.url == null || normalizedMedia.url!.isEmpty) {
          return (ok: false, error: normalizedMedia.reason ?? '媒体地址无效');
        }
        await handle.openMedia(
          url: normalizedMedia.url!,
          headers: _coerceHeaders(act['headers']),
          title: '${act['title'] ?? ''}'.trim(),
        );
        return (ok: true, error: null);
      case 'clearSiteData':
        await handle.clearSiteData(url: act['url']?.toString());
        return (ok: true, error: null);
      case 'syncCookie':
        await handle.syncCookie(url: act['url']?.toString());
        return (ok: true, error: null);
      case 'setTabMuted':
        await handle.setMuted(act['muted'] != false);
        return (ok: true, error: null);
      case 'closeTab':
        await handle.closeTab(tabId: tabId.isEmpty ? null : tabId);
        return (ok: true, error: null);
      default:
        return (ok: false, error: '不支持的 webCommand 指令: $command');
    }
  }

  static Map<String, String> _coerceHeaders(dynamic raw) {
    final headers = <String, String>{};
    if (raw is Map) {
      raw.forEach((k, v) {
        final key = '$k'.trim();
        if (key.isNotEmpty) headers[key] = '${v ?? ''}';
      });
    }
    return headers;
  }
}
