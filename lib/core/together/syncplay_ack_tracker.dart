/// Syncplay 公共服务器与自定义轻节点解析、协议在途回执追踪及报构造器
const String defaultSyncPlayEndpoint = 'syncplay.pl:8996';

const List<String> officialSyncPlayFallbackPool = [
  'syncplay.pl:8996',
  'syncplay.pl:8997',
  'syncplay.pl:8998',
  'syncplay.pl:8999',
  'syncplay.pl:8995',
];

const Set<String> officialSyncPlayEndpoints = {
  'syncplay.pl:8995',
  'syncplay.pl:8996',
  'syncplay.pl:8997',
  'syncplay.pl:8998',
  'syncplay.pl:8999',
};

class SyncPlayEndpoint {
  const SyncPlayEndpoint({required this.host, required this.port});

  final String host;
  final int port;

  bool get isOfficial => officialSyncPlayEndpoints.contains('${host.toLowerCase()}:$port');
  String get label => '$host:$port';
}

/// 解析 `host:port`（兼容 `[::1]:8996` IPv6 形式），非法返回 null
SyncPlayEndpoint? parseSyncPlayEndpoint(String input) {
  final text = input.trim();
  if (text.isEmpty) return null;

  String host;
  String portText;
  if (text.startsWith('[')) {
    final close = text.indexOf(']');
    if (close == -1) return null;
    host = text.substring(0, close + 1);
    final rest = text.substring(close + 1);
    if (!rest.startsWith(':')) return null;
    portText = rest.substring(1);
  } else {
    final colon = text.lastIndexOf(':');
    if (colon == -1) return null;
    host = text.substring(0, colon);
    portText = text.substring(colon + 1);
  }

  host = host.trim();
  portText = portText.trim();
  if (host.isEmpty || portText.isEmpty) return null;
  final port = int.tryParse(portText);
  if (port == null || port <= 0 || port > 65535) return null;
  return SyncPlayEndpoint(host: host, port: port);
}

/// 跟踪 Syncplay 服务端 `ignoringOnTheFly.server` 与 `latencyCalculation` 回执，
/// 防止服务器在 12.5 秒协议超时后静默踢出未回执客户端。
class SyncplayAckTracker {
  int _server = 0;
  double _latencyCalculation = 0;

  void observe(Map<String, dynamic> state) {
    final ignoring = state['ignoringOnTheFly'];
    if (ignoring is Map) {
      final server = ignoring['server'];
      if (server is num) _server = server.toInt();
    }
    final ping = state['ping'];
    if (ping is Map) {
      final stamp = ping['latencyCalculation'];
      if (stamp is num) _latencyCalculation = stamp.toDouble();
    }
  }

  Map<String, dynamic>? takeOutgoing() {
    if (_server == 0) return null;
    final out = <String, dynamic>{'server': _server};
    _server = 0;
    return out;
  }

  double? takeLatencyCalculation() {
    final value = _latencyCalculation;
    _latencyCalculation = 0;
    return value == 0 ? null : value;
  }

  void reset() {
    _server = 0;
    _latencyCalculation = 0;
  }
}

Map<String, dynamic> buildSyncplayStatePayload({
  required double positionSeconds,
  required bool paused,
  required bool doSeek,
  required double clientLatencyCalculation,
  required double clientRtt,
  Map<String, dynamic>? ignoringOnTheFly,
  double? latencyCalculation,
}) {
  final ping = <String, dynamic>{
    'clientLatencyCalculation': clientLatencyCalculation,
    'clientRtt': clientRtt,
    if (latencyCalculation != null) 'latencyCalculation': latencyCalculation,
  };
  return <String, dynamic>{
    'ping': ping,
    'playstate': {
      'position': positionSeconds,
      'paused': paused,
      if (doSeek) 'doSeek': true,
    },
    if (ignoringOnTheFly != null) 'ignoringOnTheFly': ignoringOnTheFly,
  };
}
