import 'dart:io';
import 'dart:math';

/// 本地媒体代理访问控制与投屏短期令牌守卫。
class LocalMediaProxyGuard {
  LocalMediaProxyGuard._();

  static final Random _rng = Random.secure();
  static final Set<String> _validCastTokens = {};

  /// 生成仅用于局域网投屏单次/短期访问的随机令牌（上限 64 条避免内存堆积）。
  static String issueCastToken() {
    if (_validCastTokens.length >= 64) {
      _validCastTokens.remove(_validCastTokens.first);
    }
    final bytes = List<int>.generate(16, (_) => _rng.nextInt(256));
    final token = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    _validCastTokens.add(token);
    return token;
  }

  /// 判断请求是否来自本机回环地址。
  static bool isLoopbackRequest(HttpRequest request) {
    final addr = request.connectionInfo?.remoteAddress;
    if (addr == null) return true;
    if (addr.isLoopback) return true;
    final raw = addr.address.toLowerCase();
    return raw == '127.0.0.1' || raw == '::1' || raw == '::ffff:127.0.0.1';
  }

  /// 非回环来源仅允许访问带有效投屏令牌的 `/proxy` 或 `/cached-m3u8/` 资源。
  static bool isAllowedRemoteRequest(HttpRequest request) {
    if (isLoopbackRequest(request)) return true;
    final path = request.uri.path;
    final isMediaPath = path == '/proxy' || path.startsWith('/cached-m3u8/');
    if (!isMediaPath) return false;
    final token = (request.uri.queryParameters['cast_token'] ?? '').trim();
    return token.isNotEmpty && _validCastTokens.contains(token);
  }
}
