import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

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
/// 从 Mowen559/deepcloud-rules 的 keys-index.json / keys/vault.json 动态同步凭据，
/// 支持 evalPrivateJS 动态密钥池自动追加与多源服务密钥动态下发。
typedef RuleVaultSnapshot = (List<String>, Map<String, ServiceSecret>);

class RuleKeyVaultService {
  static final RuleKeyVaultService instance = RuleKeyVaultService._internal();
  factory RuleKeyVaultService() => instance;
  RuleKeyVaultService._internal();

  /// 与 PC 端、MarketService 一致的多路镜像加速源
  static const List<String> keyVaultSources = [
    'https://fastly.jsdelivr.net/gh/Mowen559/deepcloud-rules@main/keys-index.json',
    'https://ghproxy.net/https://raw.githubusercontent.com/Mowen559/deepcloud-rules/main/keys-index.json',
    'https://testingcf.jsdelivr.net/gh/Mowen559/deepcloud-rules@main/keys-index.json',
    'https://cdn.jsdelivr.net/gh/Mowen559/deepcloud-rules@main/keys-index.json',
    'https://raw.githubusercontent.com/Mowen559/deepcloud-rules/main/keys-index.json',
  ];

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 6),
      receiveTimeout: const Duration(seconds: 10),
      responseType: ResponseType.plain,
    ),
  );

  /// 内存缓存密钥 (脱敏 Base64 编码存储，运行时动态解码)
  static final List<String> _seedKeys = const [
    'aGs2NjY2NjY2MTA5',
    'MTIzNDU2Nzg5MGtra2s=',
    'SnV5dWU=',
    'U3JjSnU=',
    'SnV5aW5nMg==',
    'SnVqaWV4aQ==',
    'SnVqaWV4aTI=',
    'ZmluZEl0ZW1z',
    'ZXhwYW5kU2VhcmNo',
    'MTIzNDU2Nzg5MDEyMzQ1Ng==',
    'ZnlzeXM=',
    'aGlrZXJ2aWV3',
    'SGlrZXJWaWV3',
    'ZGFvemhhbmc=',
    'RGFvWmhhbmc=',
    'aGFpamlhbw==',
    'eWZyZWU=',
    'ZHkyMDIw',
    'aGR5',
    'aGlrZXI=',
    'aGlrZXI2NjY=',
    'aGlrZXI4ODg=',
    'Y3Nkb3du',
    'MTIzNDU2Nzg5MA==',
    'MTIzNDU2',
    'ODg4ODg4ODg=',
    'NjY2NjY2NjY=',
    'MDAwMDAwMDAwMDAwMDAwMA==',
  ];

  final List<String> _evalPrivateKeys = _seedKeys
      .map((b) {
        try {
          return utf8.decode(base64Decode(b));
        } catch (_) {
          return b;
        }
      })
      .toList();

  final Map<String, ServiceSecret> _services = {};
  bool _isSynced = false;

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

  List<String> get evalPrivateKeys => List.unmodifiable(_evalPrivateKeys);

  ServiceSecret? getService(String serviceKey) => _services[serviceKey];

  Map<String, dynamic>? getServiceCredentials(String serviceKey) {
    final s = _services[serviceKey];
    if (s == null) return null;
    return Map<String, dynamic>.from(s.credentials);
  }

  /// 异步从远端密钥库增量拉取并注入本地引擎
  Future<bool> syncVault({bool force = false}) async {
    if (_isSynced && !force) return true;

    final ts = DateTime.now().millisecondsSinceEpoch;
    for (final base in keyVaultSources) {
      final sep = base.contains('?') ? '&' : '?';
      final url = '$base${sep}_t=$ts';
      try {
        final resp = await _dio.get<String>(url);
        if (resp.statusCode != null && resp.statusCode! >= 200 && resp.statusCode! < 300 && resp.data != null) {
          final data = jsonDecode(resp.data!);
          if (data is Map) {
            // 1. 同步 evalPrivateJS 密钥
            if (data['evalPrivateJS'] is Map && data['evalPrivateJS']['keys'] is List) {
              final newKeys = (data['evalPrivateJS']['keys'] as List).map((e) => e.toString()).toList();
              for (final k in newKeys) {
                if (k.trim().isNotEmpty && !_evalPrivateKeys.contains(k.trim())) {
                  _evalPrivateKeys.add(k.trim());
                }
              }
            }

            // 2. 同步 services 凭据
            if (data['services'] is Map) {
              final sMap = data['services'] as Map;
              sMap.forEach((k, v) {
                if (v is Map) {
                  _services[k.toString()] = ServiceSecret.fromJson(Map<String, dynamic>.from(v));
                }
              });
            }

            _isSynced = true;
            debugPrint('[RuleKeyVaultService] 成功从远端密钥库同步最新凭据 (${_services.keys.join(", ")})');
            return true;
          }
        }
      } catch (e) {
        // 多镜像并发/轮询重试期间静默忽略单点网络抖动，避免控制台产生大量超时报警噪音
      }
    }
    debugPrint('[RuleKeyVaultService] 远端密钥库所有镜像源均不可达，保留本地默认密钥池');
    return false;
  }
}
