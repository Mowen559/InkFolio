import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../auth/cloud_auth_service.dart';
import '../database/app_database.dart';
import 'community_support_links.dart';

class SponsorConfigSnapshot {
  final bool enabled;
  final String title;
  final String badge;
  final String subtitle;
  final String scanHint;
  final String homepageUrl;
  final bool hasCloudQr;
  final String qrVersion;
  final Uint8List? qrBytes;

  const SponsorConfigSnapshot({
    this.enabled = true,
    this.title = '爱发电赞助码',
    this.badge = '爱发电',
    this.subtitle = '如果这个跨端工具对您有所帮助，欢迎通过爱发电为作者发电，鼓励项目持续迭代与维护。',
    this.scanHint = '扫码支持莫问创作 deepcloud 墨海云笈',
    this.homepageUrl = '',
    this.hasCloudQr = false,
    this.qrVersion = '',
    this.qrBytes,
  });

  factory SponsorConfigSnapshot.fromJson(Map<String, dynamic> j, {Uint8List? qrBytesOverride}) {
    Uint8List? bytes = qrBytesOverride;
    final b64 = j['qrBase64']?.toString() ?? '';
    if (bytes == null && b64.isNotEmpty) {
      try {
        bytes = base64Decode(b64);
      } catch (_) {}
    }
    final rawUrl = (j['homepageUrl'] ?? '').toString().trim();
    return SponsorConfigSnapshot(
      enabled: j['enabled'] != false,
      title: (j['title'] ?? '').toString().trim().isNotEmpty ? j['title'].toString().trim() : '爱发电赞助码',
      badge: (j['badge'] ?? '').toString().trim().isNotEmpty ? j['badge'].toString().trim() : '爱发电',
      subtitle: (j['subtitle'] ?? '').toString().trim().isNotEmpty
          ? j['subtitle'].toString().trim()
          : '如果这个跨端工具对您有所帮助，欢迎通过爱发电为作者发电，鼓励项目持续迭代与维护。',
      scanHint: (j['scanHint'] ?? '').toString().trim().isNotEmpty
          ? j['scanHint'].toString().trim()
          : '扫码支持莫问创作 deepcloud 墨海云笈',
      homepageUrl: CommunitySupportLinks.isSafeExternalUrl(rawUrl) ? rawUrl : '',
      hasCloudQr: j['hasCloudQr'] == true,
      qrVersion: (j['qrVersion'] ?? '').toString().trim(),
      qrBytes: bytes,
    );
  }

  Map<String, dynamic> toStorageJson() => {
        'enabled': enabled,
        'title': title,
        'badge': badge,
        'subtitle': subtitle,
        'scanHint': scanHint,
        'homepageUrl': homepageUrl,
        'hasCloudQr': hasCloudQr,
        'qrVersion': qrVersion,
        if (qrBytes != null && qrBytes!.isNotEmpty) 'qrBase64': base64Encode(qrBytes!),
      };
}

/// 云端赞赏配置与二维码持久缓存服务
/// 下载后的二维码与文案写入 SQLite app_vars 持久化表，不受 CacheManagerService 用户清缓存影响
class SponsorConfigService {
  SponsorConfigService._();
  static final SponsorConfigService instance = SponsorConfigService._();

  static const String cacheStorageKey = '__cloud_sponsor_config_v1__';

  final ValueNotifier<SponsorConfigSnapshot> configNotifier =
      ValueNotifier<SponsorConfigSnapshot>(const SponsorConfigSnapshot());

  Future<SponsorConfigSnapshot> hydrateLocalCache() async {
    try {
      final raw = await AppDatabase.instance.getVar(cacheStorageKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final snap = SponsorConfigSnapshot.fromJson(Map<String, dynamic>.from(decoded));
          configNotifier.value = snap;
          return snap;
        }
      }
    } catch (_) {}
    return configNotifier.value;
  }

  Future<SponsorConfigSnapshot> syncFromCloud({bool persistCache = true}) async {
    final current = configNotifier.value;
    try {
      final base = CloudAuthService.instance.serverBaseUrl;
      final metaResp = await CloudAuthService.instance.dio.get('$base/api/v1/system/public/sponsor');
      final body = metaResp.data;
      final dynamic rawData = body is Map ? body['data'] : body;
      if (rawData is! Map) return current;

      final metaMap = Map<String, dynamic>.from(rawData);
      final serverHasQr = metaMap['hasCloudQr'] == true;
      final serverVersion = (metaMap['qrVersion'] ?? '').toString().trim();

      Uint8List? nextQrBytes;
      if (serverHasQr) {
        final cacheHit = current.qrBytes != null &&
            current.qrBytes!.isNotEmpty &&
            serverVersion.isNotEmpty &&
            current.qrVersion == serverVersion;
        if (cacheHit) {
          nextQrBytes = current.qrBytes;
        } else {
          final qrResp = await CloudAuthService.instance.dio.get<List<int>>(
            '$base/api/v1/system/public/sponsor/qr${serverVersion.isNotEmpty ? '?v=$serverVersion' : ''}',
            options: Options(responseType: ResponseType.bytes),
          );
          final data = qrResp.data;
          if (data != null && data.isNotEmpty) {
            nextQrBytes = Uint8List.fromList(data);
          } else if (current.qrBytes != null && current.qrBytes!.isNotEmpty) {
            nextQrBytes = current.qrBytes;
          }
        }
      }

      final next = SponsorConfigSnapshot.fromJson(metaMap, qrBytesOverride: nextQrBytes);
      configNotifier.value = next;
      if (persistCache) {
        try {
          await AppDatabase.instance.putVar(cacheStorageKey, jsonEncode(next.toStorageJson()));
        } catch (_) {}
      }
      return next;
    } catch (e) {
      debugPrint('[SponsorConfigService] syncFromCloud fallback: $e');
      return current;
    }
  }

  @visibleForTesting
  void setForTesting(SponsorConfigSnapshot snapshot) {
    configNotifier.value = snapshot;
  }

  @visibleForTesting
  void resetForTesting() {
    configNotifier.value = const SponsorConfigSnapshot();
  }
}
