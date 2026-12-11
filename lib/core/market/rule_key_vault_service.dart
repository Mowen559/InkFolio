import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../network/http_client.dart';
import '../network/smart_http_executor.dart';

/// 密钥库服务实例实体
class ServiceSecret {
  final String name;
  final String? author;
  final String? category;
  final String? description;
  final String? algorithm;
  final Map<String, dynamic> credentials;
  final List<String> apiPool;
  final Map<String, dynamic> extra;

  ServiceSecret({
    required this.name,
    this.author,
    this.category,
    this.description,
    this.algorithm,
    this.credentials = const {},
    this.apiPool = const [],
    this.extra = const {},
  });

  factory ServiceSecret.fromJson(Map<String, dynamic> json) {
    final creds = json['credentials'] is Map ? Map<String, dynamic>.from(json['credentials']) : <String, dynamic>{};
    final apis = json['apiPool'] is List
        ? (json['apiPool'] as List).map((e) => e.toString()).toList()
        : (json['gateways'] is Map && json['gateways']['apiHost'] != null ? [json['gateways']['apiHost'].toString()] : <String>[]);
    
    return ServiceSecret(
      name: json['name']?.toString() ?? '未知服务',
      author: json['author']?.toString(),
      category: json['category']?.toString(),
      description: json['description']?.toString(),
      algorithm: json['algorithm']?.toString(),
      credentials: creds,
      apiPool: apis,
      extra: Map<String, dynamic>.from(json),
    );
  }

  String? getCredential(String key) => credentials[key]?.toString();
}

/// 集中密钥库与凭据管理中枢 (RuleKeyVaultService)
///
/// 从第三方规则仓库 cloudcat223/deepcloud-rules 的 keys-index.json / keys/vault.json 动态同步凭据，
/// 支持 evalPrivateJS 动态密钥池自动追加与多源服务密钥动态下发。
typedef RuleVaultSnapshot = (List<String>, Map<String, ServiceSecret>);

class RuleKeyVaultService {
  static final RuleKeyVaultService instance = RuleKeyVaultService._internal();
  factory RuleKeyVaultService() => instance;
  RuleKeyVaultService._internal();

  /// 与 PC 端、MarketService 一致的多路镜像加速源
  static const List<String> keyVaultSources = [
    'https://fastly.jsdelivr.net/gh/cloudcat223/deepcloud-rules@main/keys-index.json',
    'https://ghproxy.net/https://raw.githubusercontent.com/cloudcat223/deepcloud-rules/main/keys-index.json',
    'https://testingcf.jsdelivr.net/gh/cloudcat223/deepcloud-rules@main/keys-index.json',
    'https://cdn.jsdelivr.net/gh/cloudcat223/deepcloud-rules@main/keys-index.json',
    'https://raw.githubusercontent.com/cloudcat223/deepcloud-rules/main/keys-index.json',
  ];

  @visibleForTesting
  Future<String?> Function(String url, CancelToken cancelToken)? debugFetchOverride;

  /// 内存缓存密钥
  final List<String> _evalPrivateKeys = [
    'hk6666666109',
    '1234567890kkkk',
    'Juyue',
    'SrcJu',
    'Juying2',
    'Jujiexi',
    'Jujiexi2',
    'findItems',
    'expandSearch',
    '1234567890123456',
    'fysys',
    'hikerview',
    'HikerView',
    'daozhang',
    'DaoZhang',
    'haijiao',
    'yfree',
    'dy2020',
    'hdy',
    'hiker',
    'hiker666',
    'hiker888',
    'csdown',
    '1234567890',
    '123456',
    '88888888',
    '66666666',
    '0000000000000000',
  ];

  final Map<String, ServiceSecret> _services = {};
  bool _isSynced = false;
  int _lastSyncAttempt = 0;

  RuleVaultSnapshot get snapshot =>
      (List.of(_evalPrivateKeys), Map.of(_services));

  void loadSnapshot(RuleVaultSnapshot snapshot) {
    final (keys, services) = snapshot;
    _evalPrivateKeys
      ..clear()
      ..addAll(keys);
    _services
      ..clear()
      ..addAll(services);
  }

  void updateEvalPrivateKeys(List<String> keys) {
    for (final k in keys) {
      final clean = k.trim();
      if (clean.isNotEmpty && !_evalPrivateKeys.contains(clean)) {
        _evalPrivateKeys.add(clean);
      }
    }
  }

  List<String> get evalPrivateKeys => List.unmodifiable(_evalPrivateKeys);

  ServiceSecret? getService(String serviceKey) => _services[serviceKey];

  Map<String, dynamic>? getServiceCredentials(String serviceKey) {
    final s = _services[serviceKey];
    if (s == null) return null;
    return Map<String, dynamic>.from(s.credentials);
  }

  /// 异步从远端密钥库并发竞速拉取并注入本地引擎（消除串行超时等待）
  Future<bool> syncVault({bool force = false}) async {
    if (_isSynced && !force) return true;
    final now = DateTime.now().millisecondsSinceEpoch;
    // 5 分钟冷却期，避免多 Isolate 连续触发全量镜像超时报警
    if (!force && (now - _lastSyncAttempt) < 300000) return false;
    _lastSyncAttempt = now;

    final completer = Completer<bool>();
    final cancelToken = CancelToken();
    var remaining = keyVaultSources.length;

    Future<void> probeSource(String base) async {
      final sep = base.contains('?') ? '&' : '?';
      final url = '$base${sep}_t=$now';
      try {
        final String? rawBody;
        if (debugFetchOverride != null) {
          rawBody = await debugFetchOverride!(url, cancelToken);
        } else {
          final resp = await SmartHttpExecutor.sendRequest(
            url: url,
            directDio: AppHttpClient.instance.directDio,
            proxyDio: AppHttpClient.instance.dio,
            nativeDio: AppHttpClient.instance.nativeDio,
            cancelToken: cancelToken,
            options: Options(
              sendTimeout: const Duration(milliseconds: 2500),
              receiveTimeout: const Duration(milliseconds: 3500),
              responseType: ResponseType.plain,
            ),
          );
          final code = resp.statusCode ?? 0;
          rawBody = (code >= 200 && code < 300) ? resp.data?.toString() : null;
        }
        if (rawBody != null && rawBody.isNotEmpty) {
          final data = jsonDecode(rawBody);
          if (data is Map && !completer.isCompleted) {
            _applyRemoteVaultPayload(data);
            _isSynced = true;
            if (!cancelToken.isCancelled) cancelToken.cancel('vault_synced');
            debugPrint('[RuleKeyVaultService] 成功从远端密钥库同步最新凭据 (${_services.keys.join(", ")})');
            completer.complete(true);
            return;
          }
        }
      } catch (_) {
        // 并发竞速期间忽略单源失败，由下方计数收口
      } finally {
        remaining--;
        if (remaining <= 0 && !completer.isCompleted) {
          debugPrint('[RuleKeyVaultService] 远端密钥库所有镜像源均不可达，保留本地默认密钥池');
          completer.complete(false);
        }
      }
    }

    for (final base in keyVaultSources) {
      unawaited(probeSource(base));
    }
    return completer.future;
  }

  void _applyRemoteVaultPayload(Map data) {
    if (data['evalPrivateJS'] is Map && data['evalPrivateJS']['keys'] is List) {
      final newKeys = (data['evalPrivateJS']['keys'] as List).map((e) => e.toString()).toList();
      for (final k in newKeys) {
        if (k.trim().isNotEmpty && !_evalPrivateKeys.contains(k.trim())) {
          _evalPrivateKeys.add(k.trim());
        }
      }
    }
    if (data['services'] is Map) {
      final sMap = data['services'] as Map;
      sMap.forEach((k, v) {
        if (v is Map) {
          _services[k.toString()] = ServiceSecret.fromJson(Map<String, dynamic>.from(v));
        }
      });
    }
  }
}
