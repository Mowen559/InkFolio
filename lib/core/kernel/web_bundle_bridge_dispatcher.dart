import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Color;
import '../player/local_media_proxy_router.dart';
import 'bridge_namespace_registry.dart';

/// `webBundle` 零代理直驱桥接分发器（可脱离 WebView/BuildContext 独立单测）
class WebBundleBridgeDispatcher {
  static const Set<String> allowedNavigateTools = {
    'open_search',
    'switch_rule',
    'navigate',
    'resume_history',
  };

  static const Set<String> allowedHttpMethods = {
    'GET',
    'POST',
    'PUT',
    'DELETE',
    'HEAD',
  };

  static const int maxHttpResponseBytes = 2 * 1024 * 1024;
  static const int maxHttpRedirects = 5;
  static const int maxStorageKeyLength = 128;
  static const int maxStorageValueBytes = 64 * 1024;
  static const int toastCooldownMs = 800;
  static const Set<int> defaultBlockedPorts = {18100};
  static final Map<String, DateTime> _lastToastByProvider = {};

  static void resetToastThrottleForTest() => _lastToastByProvider.clear();

  static bool _isPrivateIpv4Octets(int a, int b) =>
      a == 0 || a == 10 || a == 127 || (a == 100 && b >= 64 && b <= 127) ||
      (a == 169 && b == 254) || (a == 172 && b >= 16 && b <= 31) || (a == 192 && b == 168);

  static bool isBlockedAddress(InternetAddress addr) {
    final raw = addr.rawAddress;
    if (addr.isLoopback || addr.isLinkLocal || addr.isMulticast) return true;
    if (addr.type == InternetAddressType.IPv4 && raw.length == 4) {
      return _isPrivateIpv4Octets(raw[0], raw[1]);
    }
    if (addr.type == InternetAddressType.IPv6 && raw.length == 16) {
      if (raw.every((x) => x == 0)) return true;
      final isV4Mapped = raw[10] == 0xFF && raw[11] == 0xFF && raw.take(10).every((x) => x == 0);
      if (isV4Mapped) return _isPrivateIpv4Octets(raw[12], raw[13]);
      return (raw[0] & 0xFE) == 0xFC || (raw[0] == 0xFE && (raw[1] & 0xC0) == 0x80);
    }
    return true;
  }

  static Future<String?> validateHttpUri(
    Uri uri, {
    Set<int> blockedPorts = defaultBlockedPorts,
    bool allowPrivateNetwork = false,
  }) async {
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      return '仅允许 http/https 请求';
    }
    final host = uri.host.trim().toLowerCase();
    if (host.isEmpty) return '目标主机为空';
    final effectivePort = uri.hasPort ? uri.port : (uri.scheme == 'https' ? 443 : 80);
    if (blockedPorts.contains(effectivePort)) {
      return '出于安全策略，禁止访问宿主受保护端口: $effectivePort';
    }
    if (!allowPrivateNetwork) {
      if (host == 'localhost' || host.endsWith('.localhost') || host == '0.0.0.0' || host == '::1') {
        return '出于安全策略，禁止访问本机回环地址: $host';
      }
      final literal = InternetAddress.tryParse(host);
      if (literal != null) {
        if (isBlockedAddress(literal)) return '出于安全策略，禁止访问内网或回环地址: $host';
      } else {
        try {
          final addrs = await InternetAddress.lookup(host).timeout(const Duration(seconds: 5));
          if (addrs.any(isBlockedAddress)) {
            return '出于安全策略，目标域名解析至内网或回环地址: $host';
          }
        } catch (_) {
          // 域名暂不可解析时交由底层请求返回网络错误
        }
      }
    }
    return null;
  }

  final String providerId;
  final List<String> permissions;
  final List<String> Function()? permissionsProvider;
  final Map<String, dynamic> Function()? readOnlyContextProvider;
  final Map<String, dynamic> Function()? playerSnapshotProvider;
  final Map<String, dynamic> Function()? themeTokensProvider;
  final Future<String?> Function(String storageKey)? storageGet;
  final Future<void> Function(String storageKey, String value)? storageSet;
  final Future<void> Function(String storageKey)? storageRemove;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic> payload)? httpProxy;
  final Future<({bool ok, String message})> Function(
    String command,
    Map<String, dynamic> payload,
  )? playerCommand;
  final Future<({bool ok, String message, Map<String, dynamic>? data})> Function({
    String format,
    int timeoutMs,
    int? maxWidth,
    int quality,
  })? frameCapturer;
  final ({bool ok, String message, Map<String, dynamic>? data}) Function()?
      capabilitiesProvider;
  final Future<({bool ok, String message, Map<String, dynamic> data})> Function(
    Map<String, dynamic> patch,
  )? configApplier;
  final Future<dynamic> Function({
    required String role,
    required String pipeline,
    required Map<String, dynamic> params,
    required String mode,
    required String protocol,
  })? roleInvoker;
  final Future<({bool ok, String message, dynamic data})> Function(
    String tool,
    Map<String, dynamic> args,
  )? navigatorInvoker;
  final Future<bool> Function(Uri uri)? openUrl;
  final void Function(String message)? showToast;
  final bool Function(String eventName, Map<String, dynamic> payload)? slotEventEmitter;
  final Future<Map<String, dynamic>> Function(String action, Map<String, dynamic> payload)? browserDebugHandler;
  final Future<Map<String, dynamic>> Function(String action, Map<String, dynamic> payload)? proxyHandler;

  const WebBundleBridgeDispatcher({
    required this.providerId, required this.permissions, this.permissionsProvider,
    this.readOnlyContextProvider, this.playerSnapshotProvider, this.themeTokensProvider,
    this.storageGet, this.storageSet, this.storageRemove, this.httpProxy,
    this.playerCommand, this.frameCapturer, this.capabilitiesProvider, this.configApplier,
    this.roleInvoker, this.navigatorInvoker, this.openUrl, this.showToast,
    this.slotEventEmitter, this.browserDebugHandler, this.proxyHandler,
  });

  List<String> get _activePermissions => permissionsProvider?.call() ?? permissions;

  String storageKey(String key) => 'slot_bundle:$providerId:$key';

  String? _validateStorageKey(String key) {
    if (key.isEmpty || key.length > maxStorageKeyLength) {
      return '存储键名须为 1~$maxStorageKeyLength 个字符';
    }
    return null;
  }

  /// 将 Flutter `Color` 转为标准 `#RRGGBB` 大写十六进制字符串
  static String hexColor(Color color) {
    final rgb = color.value & 0xFFFFFF;
    return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
  }

  /// 默认浅色主题令牌兜底（宿主注入 `themeTokensProvider` 时以实时主题为准）
  static Map<String, dynamic> defaultThemeTokens() => const {
        'isDark': false,
        'brightness': 'light',
        'primary': '#6750A4',
        'background': '#FFFBFE',
        'surface': '#FFFBFE',
        'onSurface': '#1C1B1F',
        'border': '#79747E',
      };

  Future<Map<String, dynamic>> handleRawArgs(List<dynamic> args) async {
    if (args.isEmpty || args.first is! Map) {
      return {'ok': false, 'message': 'invalid args'};
    }
    final req = Map<String, dynamic>.from(args.first as Map);
    final method = '${req['method'] ?? ''}'.trim();
    final payload = req['payload'] is Map
        ? Map<String, dynamic>.from(req['payload'] as Map)
        : const <String, dynamic>{};
    return dispatch(method, payload);
  }

  Future<Map<String, dynamic>> dispatch(
    String rawMethod,
    Map<String, dynamic> payload,
  ) async {
    final method = rawMethod.trim();
    final perms = _activePermissions;
    switch (method) {
      case 'getContext':
        final base = readOnlyContextProvider?.call() ?? const <String, dynamic>{};
        return {
          'ok': true,
          'data': {
            ...base,
            if (perms.contains('player.read') && playerSnapshotProvider != null)
              'player': playerSnapshotProvider!(),
          },
        };
      case 'host.themeTokens':
        return {
          'ok': true,
          'data': themeTokensProvider?.call() ?? defaultThemeTokens(),
        };
      case 'slot.emit':
        final evName = '${payload['event'] ?? payload['name'] ?? ''}'.trim();
        if (evName.isEmpty) return {'ok': false, 'message': '缺少事件名称 event'};
        final evData = payload['payload'] is Map ? Map<String, dynamic>.from(payload['payload'] as Map) : <String, dynamic>{'value': payload['payload']};
        final emitted = slotEventEmitter?.call(evName, evData) ?? false;
        return {'ok': emitted, 'message': emitted ? 'ok' : '未连接父插槽事件通道'};
      case 'player.command':
        final cmd = '${payload['command'] ?? ''}';
        final fn = playerCommand;
        if (fn == null) return {'ok': false, 'message': '播放器桥未挂载'};
        final res = await fn(cmd, payload);
        return {'ok': res.ok, 'message': res.message};
      case 'media.play':
        if (!perms.contains('player.control')) {
          return {'ok': false, 'message': '未授权 player.control'};
        }
        final fn = playerCommand;
        if (fn == null) return {'ok': false, 'message': '播放器桥未挂载'};
        final res = await fn('play', {...payload, 'command': 'play'});
        return {'ok': res.ok, 'message': res.message};
      case 'player.captureFrame':
        if (!perms.contains('player.capture')) {
          return {'ok': false, 'message': '未授权 player.capture'};
        }
        final cap = frameCapturer;
        if (cap == null) return {'ok': false, 'message': '抓帧桥未挂载'};
        final format = '${payload['format'] ?? 'image/jpeg'}'.trim();
        final timeoutMs = int.tryParse('${payload['timeoutMs'] ?? 3000}') ?? 3000;
        final maxWidth = payload['maxWidth'] == null ? null : int.tryParse('${payload['maxWidth']}');
        final quality = int.tryParse('${payload['quality'] ?? 80}') ?? 80;
        final res = await cap(
          format: format.isEmpty ? 'image/jpeg' : format,
          timeoutMs: timeoutMs,
          maxWidth: maxWidth,
          quality: quality,
        );
        return {
          'ok': res.ok,
          'message': res.message,
          if (res.data != null) 'data': res.data,
        };
      case 'player.getCapabilities':
        if (!perms.contains('player.read')) {
          return {'ok': false, 'message': '未授权 player.read'};
        }
        final cp = capabilitiesProvider;
        if (cp == null) return {'ok': false, 'message': '能力探针桥未挂载'};
        final res = cp();
        return {
          'ok': res.ok,
          'message': res.message,
          if (res.data != null) 'data': res.data,
        };
      case 'player.configure':
        if (!perms.contains('player.configure')) {
          return {'ok': false, 'message': '未授权 player.configure'};
        }
        final ap = configApplier;
        if (ap == null) return {'ok': false, 'message': '播放器配置桥未挂载'};
        final patch = payload['patch'] is Map
            ? Map<String, dynamic>.from(payload['patch'] as Map)
            : Map<String, dynamic>.from(payload);
        final res = await ap(patch);
        return {'ok': res.ok, 'message': res.message, 'data': res.data};
      case 'storage.get':
        if (!perms.contains('storage.isolated')) {
          return {'ok': false, 'message': '未授权 storage.isolated'};
        }
        final gKey = '${payload['key'] ?? ''}'.trim();
        final gErr = _validateStorageKey(gKey);
        if (gErr != null) return {'ok': false, 'message': gErr};
        final reader = storageGet;
        if (reader == null) return {'ok': false, 'message': '存储桥未挂载'};
        return {'ok': true, 'data': await reader(storageKey(gKey))};
      case 'storage.set':
        if (!perms.contains('storage.isolated')) {
          return {'ok': false, 'message': '未授权 storage.isolated'};
        }
        final sKey = '${payload['key'] ?? ''}'.trim();
        final sErr = _validateStorageKey(sKey);
        if (sErr != null) return {'ok': false, 'message': sErr};
        final sVal = '${payload['value'] ?? ''}';
        if (utf8.encode(sVal).length > maxStorageValueBytes) {
          return {'ok': false, 'message': '存储值超过 64KB 安全上限'};
        }
        final writer = storageSet;
        if (writer == null) return {'ok': false, 'message': '存储桥未挂载'};
        await writer(storageKey(sKey), sVal);
        return {'ok': true};
      case 'storage.remove':
        if (!perms.contains('storage.isolated')) {
          return {'ok': false, 'message': '未授权 storage.isolated'};
        }
        final rKey = '${payload['key'] ?? ''}'.trim();
        final rErr = _validateStorageKey(rKey);
        if (rErr != null) return {'ok': false, 'message': rErr};
        final remover = storageRemove;
        if (remover == null) return {'ok': false, 'message': '存储桥未挂载'};
        await remover(storageKey(rKey));
        return {'ok': true};
      case 'host.callRole':
        return _handleCallRole(payload, perms);
      case 'host.navigate':
        return _handleNavigate(payload, perms);
      case 'host.openUrl':
        if (!perms.contains('host.openUrl')) {
          return {'ok': false, 'message': '未授权 host.openUrl'};
        }
        final uri = Uri.tryParse('${payload['url'] ?? ''}');
        if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
          return {'ok': false, 'message': '非法 URL 协议'};
        }
        final launcher = openUrl;
        if (launcher == null) return {'ok': false, 'message': '外链桥未挂载'};
        final ok = await launcher(uri);
        return {'ok': ok, if (!ok) 'message': '打开外部链接失败'};
      case 'host.toast':
        if (!perms.contains('host.toast')) {
          return {'ok': false, 'message': '未授权 host.toast'};
        }
        final now = DateTime.now();
        final prev = _lastToastByProvider[providerId];
        if (prev != null && now.difference(prev).inMilliseconds < toastCooldownMs) {
          return {'ok': false, 'message': 'host.toast 调用过于频繁，请稍后再试'};
        }
        _lastToastByProvider[providerId] = now;
        showToast?.call('${payload['message'] ?? ''}');
        return {'ok': true};
      case 'http.request':
        if (!perms.contains('net.request')) {
          return {'ok': false, 'message': '未授权 net.request'};
        }
        final proxy = httpProxy ?? defaultHttpRequest;
        return proxy(payload);
      default:
        if (method.startsWith('browser.') && browserDebugHandler != null) {
          if (!perms.contains('browser.debug')) return {'ok': false, 'message': '未授权 browser.debug'};
          return browserDebugHandler!(method.substring('browser.'.length), payload);
        }
        if (method.startsWith('proxy.') && proxyHandler != null) {
          if (!perms.contains('proxy.manage')) return {'ok': false, 'message': '未授权 proxy.manage'};
          return proxyHandler!(method.substring('proxy.'.length), payload);
        }
        final dynamicRes = await BridgeNamespaceRegistry.instance.tryDispatch(
          method,
          payload,
          BridgeNamespaceCallContext(providerId: providerId, grantedPermissions: perms),
        );
        if (dynamicRes != null) return dynamicRes;
        return {'ok': false, 'message': '未知桥接方法: $method'};
    }
  }

  Future<Map<String, dynamic>> _handleCallRole(Map<String, dynamic> payload, List<String> perms) async {
    if (!perms.contains('role.invoke')) {
      return {'ok': false, 'message': '未授权 role.invoke'};
    }
    final role = '${payload['role'] ?? ''}'.trim();
    final pipeline = '${payload['pipeline'] ?? ''}'.trim();
    if (role.isEmpty || pipeline.isEmpty) {
      return {'ok': false, 'message': 'host.callRole 缺少必填参数 role 或 pipeline'};
    }
    final invoker = roleInvoker;
    if (invoker == null) {
      return {'ok': false, 'message': '生态角色调度桥未挂载'};
    }
    final params = payload['params'] is Map
        ? Map<String, dynamic>.from(payload['params'] as Map)
        : const <String, dynamic>{};
    final mode = '${payload['mode'] ?? 'first-success'}'.trim();
    final protocol = '${payload['protocol'] ?? ''}'.trim();
    try {
      final data = await invoker(
        role: role,
        pipeline: pipeline,
        params: params,
        mode: mode.isEmpty ? 'first-success' : mode,
        protocol: protocol,
      );
      return {'ok': true, 'data': data};
    } catch (e) {
      return {'ok': false, 'message': '角色调用失败: $e'};
    }
  }

  Future<Map<String, dynamic>> _handleNavigate(Map<String, dynamic> payload, List<String> perms) async {
    if (!perms.contains('host.navigate')) {
      return {'ok': false, 'message': '未授权 host.navigate'};
    }
    final tool = '${payload['tool'] ?? ''}'.trim();
    if (!allowedNavigateTools.contains(tool)) {
      return {'ok': false, 'message': '导航工具不在白名单内: $tool'};
    }
    final nav = navigatorInvoker;
    if (nav == null) {
      return {'ok': false, 'message': '宿主导航桥未挂载'};
    }
    final rawArgs = payload['args'];
    final args = rawArgs is Map ? Map<String, dynamic>.from(rawArgs) : const <String, dynamic>{};
    try {
      final res = await nav(tool, args);
      return {
        'ok': res.ok,
        'message': res.message,
        if (res.data != null) 'data': res.data,
      };
    } catch (e) {
      return {'ok': false, 'message': '导航执行失败: $e'};
    }
  }

  /// 默认受控 HTTP 代理（仅允许 http/https，逐跳校验重定向 SSRF，上限 5 跳，10s 超时，2MB 上限）
  static Future<Map<String, dynamic>> defaultHttpRequest(
    Map<String, dynamic> payload,
  ) async {
    var uri = Uri.tryParse('${payload['url'] ?? ''}'.trim());
    if (uri == null) return {'ok': false, 'message': '仅允许 http/https 请求'};
    var method = '${payload['method'] ?? 'GET'}'.trim().toUpperCase();
    if (!allowedHttpMethods.contains(method)) return {'ok': false, 'message': '不支持的 HTTP 方法: $method'};
    var body = payload['body'];
    final rawHeaders = payload['headers'];
    final headersMap = <String, String>{};
    if (rawHeaders is Map) {
      rawHeaders.forEach((k, v) {
        final key = '$k'.trim();
        if (key.isNotEmpty) headersMap[key] = '$v';
      });
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..findProxy = LocalMediaProxyRouter.instance.resolveProxyDirective;
    try {
      for (var hop = 0; hop <= maxHttpRedirects; hop++) {
        final uriErr = await validateHttpUri(uri!);
        if (uriErr != null) return {'ok': false, 'message': uriErr};
        final req = await client.openUrl(method, uri).timeout(const Duration(seconds: 10));
        req.followRedirects = false;
        headersMap.forEach(req.headers.set);
        if (body != null && method != 'GET' && method != 'HEAD') {
          req.add(utf8.encode(body is String ? body : jsonEncode(body)));
        }
        final resp = await req.close().timeout(const Duration(seconds: 10));
        final location = resp.headers.value(HttpHeaders.locationHeader);
        final isRedirect = const {301, 302, 303, 307, 308}.contains(resp.statusCode);
        if (isRedirect && location != null && location.trim().isNotEmpty) {
          await resp.drain<void>().timeout(const Duration(seconds: 5));
          if (hop >= maxHttpRedirects) return {'ok': false, 'message': '重定向次数超过安全上限 ($maxHttpRedirects)'};
          final nextUri = uri.resolve(location.trim());
          if (nextUri.scheme != uri.scheme || nextUri.host != uri.host || nextUri.port != uri.port) {
            headersMap.removeWhere((k, _) {
              final lk = k.toLowerCase();
              return lk == 'authorization' || lk == 'cookie';
            });
          }
          uri = nextUri;
          if (resp.statusCode == 303 && method != 'GET' && method != 'HEAD') {
            method = 'GET';
            body = null;
          }
          continue;
        }
        final collected = <int>[];
        await for (final chunk in resp.timeout(const Duration(seconds: 15))) {
          if (collected.length + chunk.length > maxHttpResponseBytes) {
            return {'ok': false, 'message': '响应体超过 2MB 安全上限'};
          }
          collected.addAll(chunk);
        }
        final respHeaders = <String, String>{};
        resp.headers.forEach((name, values) => respHeaders[name] = values.join(', '));
        return {
          'ok': true,
          'statusCode': resp.statusCode,
          'headers': respHeaders,
          'body': utf8.decode(collected, allowMalformed: true),
        };
      }
      return {'ok': false, 'message': '重定向次数超过安全上限 ($maxHttpRedirects)'};
    } catch (e) {
      return {'ok': false, 'message': '请求失败: $e'};
    } finally {
      client.close(force: true);
    }
  }
}
