import 'dart:convert';
import 'package:crypto/crypto.dart';

/// WebDAV V2 分域文件元数据（对标按域分片清单架构）
class WebDavDomainFileMeta {
  final String file;
  final String hash;
  final int updatedAt;
  final int count;

  const WebDavDomainFileMeta({
    required this.file,
    required this.hash,
    this.updatedAt = 0,
    this.count = 0,
  });

  Map<String, dynamic> toJson() => {
        'file': file,
        'hash': hash,
        'updatedAt': updatedAt,
        'count': count,
      };

  factory WebDavDomainFileMeta.fromJson(Map<String, dynamic> json) => WebDavDomainFileMeta(
        file: json['file']?.toString() ?? '',
        hash: json['hash']?.toString() ?? '',
        updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
        count: (json['count'] as num?)?.toInt() ?? 0,
      );
}

/// 单条规则索引项（仅当单条 hash 变化时才按需下载对应规则文件）
class WebDavRuleIndexItem {
  final String id;
  final String title;
  final String file;
  final String hash;
  final int updatedAt;

  const WebDavRuleIndexItem({
    required this.id,
    required this.title,
    required this.file,
    required this.hash,
    this.updatedAt = 0,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'file': file,
        'hash': hash,
        'updatedAt': updatedAt,
      };

  factory WebDavRuleIndexItem.fromJson(Map<String, dynamic> json) => WebDavRuleIndexItem(
        id: json['id']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        file: json['file']?.toString() ?? '',
        hash: json['hash']?.toString() ?? '',
        updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
      );
}

/// WebDAV V2 清单文件 (`sync_v2/manifest.json`)
class WebDavSyncManifestV2 {
  final int schemaVersion;
  final int updatedAt;
  final String deviceId;
  final Map<String, WebDavDomainFileMeta> domains;

  const WebDavSyncManifestV2({
    this.schemaVersion = 2,
    this.updatedAt = 0,
    this.deviceId = '',
    this.domains = const {},
  });

  Map<String, dynamic> toJson() => {
        'schemaVersion': schemaVersion,
        'updatedAt': updatedAt,
        'deviceId': deviceId,
        'domains': domains.map((k, v) => MapEntry(k, v.toJson())),
      };

  factory WebDavSyncManifestV2.fromJson(Map<String, dynamic> json) {
    final rawDomains = json['domains'];
    final parsed = <String, WebDavDomainFileMeta>{};
    if (rawDomains is Map) {
      rawDomains.forEach((k, v) {
        if (v is Map) {
          parsed[k.toString()] = WebDavDomainFileMeta.fromJson(Map<String, dynamic>.from(v));
        }
      });
    }
    return WebDavSyncManifestV2(
      schemaVersion: (json['schemaVersion'] as num?)?.toInt() ?? 2,
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
      deviceId: json['deviceId']?.toString() ?? '',
      domains: parsed,
    );
  }
}

/// WebDAV V2 域哈希与安全文件名助手
class WebDavDomainCodec {
  WebDavDomainCodec._();

  static const String baseSubDir = 'sync_v2';
  static const String manifestRelPath = 'manifest.json';

  static String sha256Text(String raw) => sha256.convert(utf8.encode(raw)).toString();

  static String sha256Json(Object? value) => sha256Text(jsonEncode(value));

  static String safeRuleFileName(String ruleId) {
    final slug = ruleId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final trimmed = slug.length > 36 ? slug.substring(0, 36) : slug;
    final digest = sha256Text(ruleId).substring(0, 10);
    return 'rules/${trimmed.isEmpty ? "item" : trimmed}_$digest.json';
  }
}
