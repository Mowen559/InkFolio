import 'dart:convert';
import '../../toolkits/magnet_tracker_store.dart';

/// 磁力 / 迅雷链接归一化与 Tracker 注入辅助器
class MagnetUriNormalizer {
  MagnetUriNormalizer._();

  /// 将 `thunder://Base64(AA...ZZ)` 还原为标准 `magnet:?` / `http(s)://` / `ed2k://`
  static String unwrapThunderUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (!trimmed.toLowerCase().startsWith('thunder://')) return trimmed;
    final b64 = trimmed.substring('thunder://'.length).trim();
    if (b64.isEmpty) return trimmed;
    try {
      final norm = base64.normalize(b64.replaceAll('-', '+').replaceAll('_', '/'));
      final bytes = base64.decode(norm);
      final decoded = utf8.decode(bytes, allowMalformed: true).trim();
      if (decoded.startsWith('AA') && decoded.endsWith('ZZ') && decoded.length > 4) {
        return decoded.substring(2, decoded.length - 2).trim();
      }
      if (decoded.startsWith('magnet:?') ||
          decoded.startsWith('http://') ||
          decoded.startsWith('https://') ||
          decoded.startsWith('ed2k://') ||
          decoded.startsWith('ftp://')) {
        return decoded;
      }
    } catch (_) {}
    return trimmed;
  }

  static const List<String> _tier1UdpHosts = [
    'tracker.opentrackr.org',
    'open.stealth.si',
    'exodus.desync.com',
    'tracker.torrent.eu.org',
    'open.demonii.com',
    'explodie.org',
    'tracker.dler.org',
    'tracker.qu.ax',
    'p4p.arenabg.com',
    'opentor.org',
  ];

  static int _trackerPriorityScore(String tracker) {
    final lower = tracker.toLowerCase();
    if (lower.startsWith('udp://')) {
      final tierIdx = _tier1UdpHosts.indexWhere(lower.contains);
      return tierIdx >= 0 ? tierIdx : 50;
    }
    if (lower.startsWith('https://')) return 100;
    if (lower.startsWith('http://')) return 200;
    return 300;
  }

  /// 向 `magnet:?` 优先按 UDP 低延迟阶梯顺序追加加速节点（去重、限长防止 URI 过长）
  static String enrichMagnetWithTrackers(
    String rawUrl,
    List<String> trackers, {
    int maxAppend = 40,
    int maxUriLength = 3200,
  }) {
    final clean = rawUrl.trim();
    if (!clean.toLowerCase().startsWith('magnet:?') || trackers.isEmpty) return clean;
    final uri = Uri.tryParse(clean);
    final existing = <String>{
      if (uri != null) ...(uri.queryParametersAll['tr'] ?? const []).map((e) => e.trim().toLowerCase()),
    };
    final ordered = trackers.map((e) => e.trim()).where((e) => e.isNotEmpty).toList()
      ..sort((a, b) => _trackerPriorityScore(a).compareTo(_trackerPriorityScore(b)));

    final sb = StringBuffer(clean);
    var appended = 0;
    for (final t in ordered) {
      if (appended >= maxAppend) break;
      if (existing.contains(t.toLowerCase())) continue;
      final fragment = '&tr=${Uri.encodeQueryComponent(t)}';
      if (sb.length + fragment.length > maxUriLength) break;
      existing.add(t.toLowerCase());
      sb.write(fragment);
      appended++;
    }
    return sb.toString();
  }

  static final RegExp _embeddedMagnetReg = RegExp(
    r'(magnet:\?[^\s<>"\x27，。；！？、】）]*xt=urn:[A-Za-z0-9:]+[^\s<>"\x27，。；！？、】）]*|thunder:\/\/[A-Za-z0-9+/=_-]{8,}|ed2k:\/\/\|file\|[^\s<>"\x27]+)',
    caseSensitive: false,
  );

  /// 结合驱动能力（非 Android 原生迅雷则先解包 `thunder://`）与本地 `trackers.txt` 准备解析链接
  static Future<String> prepareForDriver(
    String rawUrl, {
    required String driverId,
    List<String>? trackersOverride,
  }) async {
    var effective = rawUrl.trim();
    final lower = effective.toLowerCase();
    if (!lower.startsWith('magnet:?') && !lower.startsWith('thunder://') && !lower.startsWith('ed2k://')) {
      final hit = _embeddedMagnetReg.firstMatch(effective)?.group(0)?.trim();
      if (hit != null && hit.isNotEmpty) effective = hit;
    }
    effective = unwrapThunderUrl(effective);
    if (effective.toLowerCase().startsWith('magnet:?')) {
      List<String> trackers = trackersOverride ?? const [];
      if (trackersOverride == null) {
        try {
          final data = await MagnetTrackerStore.readTrackers();
          final lines = data['lines'];
          if (lines is List) trackers = lines.map((e) => '$e').toList();
        } catch (_) {}
      }
      final isThunder = driverId == 'thunder';
      effective = enrichMagnetWithTrackers(
        effective,
        trackers,
        maxAppend: isThunder ? 8 : 40,
        maxUriLength: isThunder ? 1200 : 3200,
      );
    }
    return effective;
  }
}
