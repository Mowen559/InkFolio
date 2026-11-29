import '../router/hiker_action_parser.dart';

/// 短效签名流媒体链接预判守卫
///
/// 在进入播放器或返回缓存结果前，提前识别已过期的 CDN 签名直链（如字节 VOD / 阿里云 / 网宿 / 通用 x-expires），
/// 触发规则缓存自愈刷新，避免全链路等到播放器报 403 后才补救。
class MediaUrlExpiryGuard {
  MediaUrlExpiryGuard._();

  static const int _minReasonableEpochSec = 1577836800; // 2020-01-01T00:00:00Z
  static const int _maxReasonableEpochSec = 4102444800; // 2099-12-31T00:00:00Z

  static final RegExp _byteVodHexTsRegex = RegExp(
    r'/[0-9a-f]{32}/([0-9a-f]{8})/video/',
    caseSensitive: false,
  );

  /// 剥离本地代理包装与海阔尾随 `#...#` 标记，还原真实上游媒体 URL
  static String unwrapMediaUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final extracted = HikerActionParser.extractUrlAndHeaders(trimmed).url.trim();
    final uri = Uri.tryParse(extracted);
    final inner = (uri != null &&
            uri.path == '/proxy' &&
            (uri.queryParameters['url']?.isNotEmpty ?? false))
        ? uri.queryParameters['url']!.trim()
        : extracted;
    return inner.split('#').first.trim();
  }

  /// 提取 URL 中显式或字节 VOD 路径携带的过期时间戳（Unix 秒）；无法可靠判定时返回 null
  static int? extractExpiryEpochSeconds(String rawUrl) {
    final clean = unwrapMediaUrl(rawUrl);
    final uri = Uri.tryParse(clean);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) return null;

    final lowerParams = <String, String>{
      for (final e in uri.queryParameters.entries) e.key.toLowerCase(): e.value.trim(),
    };

    for (final key in const ['x-expires', 'expires', 'expire', 'exp', 'e']) {
      final parsed = _parseReasonableEpoch(lowerParams[key]);
      if (parsed != null) return parsed;
    }

    // 阿里云 OSS / CDN auth_key=timestamp-rand-uid-md5
    final authKey = lowerParams['auth_key'];
    if (authKey != null && authKey.contains('-')) {
      final parsed = _parseReasonableEpoch(authKey.split('-').first);
      if (parsed != null) return parsed;
    }

    // 网宿 wsTime（常见 8 位十六进制或 10 位十进制秒）
    final wsTime = lowerParams['wstime'];
    if (wsTime != null && wsTime.isNotEmpty) {
      final parsed = _parseReasonableEpoch(wsTime, allowHex: true);
      if (parsed != null) return parsed;
    }

    // 字节 / 抖音 VOD 路径签名: /<32hex>/<8hex>/video/...
    final host = uri.host.toLowerCase();
    if (host.contains('douyinvod') || host.contains('zjcdn') || host.contains('bytevod')) {
      final m = _byteVodHexTsRegex.firstMatch(uri.path);
      if (m != null) {
        final parsed = _parseReasonableEpoch(m.group(1), allowHex: true);
        if (parsed != null) return parsed;
      }
    }

    return null;
  }

  /// 判断直链是否已过期（默认预留 30 秒安全余量，避免刚进播放器即 403）
  static bool isLikelyExpired(
    String rawUrl, {
    DateTime? now,
    Duration safetyMargin = const Duration(seconds: 30),
  }) {
    final expirySec = extractExpiryEpochSeconds(rawUrl);
    if (expirySec == null) return false;
    final nowSec = (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
    return expirySec <= (nowSec + safetyMargin.inSeconds);
  }

  static int? _parseReasonableEpoch(String? raw, {bool allowHex = false}) {
    if (raw == null || raw.isEmpty) return null;
    if (RegExp(r'^\d{10}$').hasMatch(raw)) {
      final val = int.tryParse(raw);
      if (val != null && val >= _minReasonableEpochSec && val <= _maxReasonableEpochSec) {
        return val;
      }
    }
    if (RegExp(r'^\d{13}$').hasMatch(raw)) {
      final val = int.tryParse(raw);
      if (val != null) {
        final sec = val ~/ 1000;
        if (sec >= _minReasonableEpochSec && sec <= _maxReasonableEpochSec) return sec;
      }
    }
    if (allowHex && RegExp(r'^[0-9a-fA-F]{8}$').hasMatch(raw)) {
      final val = int.tryParse(raw, radix: 16);
      if (val != null && val >= _minReasonableEpochSec && val <= _maxReasonableEpochSec) {
        return val;
      }
    }
    return null;
  }
}
