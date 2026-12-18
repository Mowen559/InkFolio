import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Source-scoped identifier for local live-channel state; it never stores the playback URL.
class LivePlaylistChannelIdentity {
  LivePlaylistChannelIdentity._();

  static String stableKey(String sourceId, Map<String, dynamic> channel) {
    final source = sourceId.trim();
    final tvgId = '${channel['tvgId'] ?? channel['tvg-id'] ?? ''}'.trim();
    final identity = tvgId.isNotEmpty
        ? 'tvg:$tvgId'
        : 'url:${_canonicalUrl('${channel['url'] ?? ''}')}';
    return 'live:${sha256.convert(utf8.encode('$source\u001f$identity'))}';
  }

  static String _canonicalUrl(String raw) {
    final value = raw.trim();
    final uri = Uri.tryParse(value);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      return value;
    }
    final query = uri.queryParametersAll.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final sortedQuery = <String, List<String>>{
      for (final entry in query)
        entry.key: List<String>.from(entry.value)..sort(),
    };
    return uri
        .replace(
          scheme: uri.scheme.toLowerCase(),
          host: uri.host.toLowerCase(),
          fragment: '',
          queryParameters: sortedQuery.isEmpty ? null : sortedQuery,
        )
        .toString();
  }
}
