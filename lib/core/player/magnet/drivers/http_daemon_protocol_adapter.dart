import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../magnet_models.dart';

enum MagnetDaemonFlavor { custom, rqbit, torrest }

/// 适配自定义守护、rqbit (v5+/v9+) 与 Torrest REST API 的协议转换器
class HttpDaemonProtocolAdapter {
  HttpDaemonProtocolAdapter._();

  static Future<bool> probeHealthy(HttpClient client, String baseUrl) async {
    for (final path in const ['/health', '/torrents']) {
      try {
        final req = await client.getUrl(Uri.parse('$baseUrl$path')).timeout(const Duration(seconds: 2));
        final res = await req.close().timeout(const Duration(seconds: 2));
        await res.drain<void>();
        if (res.statusCode >= 200 && res.statusCode < 400) return true;
      } catch (_) {}
    }
    return false;
  }

  static Future<MagnetDaemonFlavor> detectFlavor(HttpClient client, String baseUrl) async {
    try {
      final rootReq = await client.getUrl(Uri.parse('$baseUrl/')).timeout(const Duration(seconds: 2));
      final rootRes = await rootReq.close().timeout(const Duration(seconds: 2));
      final rootBody = await rootRes.transform(utf8.decoder).join();
      if (rootRes.statusCode == 200 && rootBody.contains('apis') && rootBody.contains('/torrents')) {
        return MagnetDaemonFlavor.rqbit;
      }
    } catch (_) {}

    try {
      final tReq = await client.getUrl(Uri.parse('$baseUrl/torrents')).timeout(const Duration(seconds: 2));
      final tRes = await tReq.close().timeout(const Duration(seconds: 2));
      final tBody = await tRes.transform(utf8.decoder).join();
      if (tRes.statusCode == 200) {
        final decoded = jsonDecode(tBody);
        if (decoded is Map && decoded['torrents'] is List) return MagnetDaemonFlavor.rqbit;
        if (decoded is List) return MagnetDaemonFlavor.torrest;
      }
    } catch (_) {}

    return MagnetDaemonFlavor.custom;
  }

  static Future<TorrentMetadataResult?> parseMagnet(
    HttpClient client,
    String baseUrl,
    MagnetDaemonFlavor flavor,
    String url,
  ) async {
    return switch (flavor) {
      MagnetDaemonFlavor.rqbit => _parseRqbit(client, baseUrl, url),
      MagnetDaemonFlavor.torrest => _parseTorrest(client, baseUrl, url),
      MagnetDaemonFlavor.custom => _parseCustom(client, baseUrl, url),
    };
  }

  static Future<TorrentMetadataResult?> _parseCustom(HttpClient client, String baseUrl, String url) async {
    final req = await client.postUrl(Uri.parse('$baseUrl/torrents/inspect'));
    req.headers.contentType = ContentType.json;
    req.write(jsonEncode({'url': url}));
    final res = await req.close().timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) return null;
    final map = jsonDecode(await res.transform(utf8.decoder).join()) as Map<String, dynamic>;
    return TorrentMetadataResult.fromMap(map);
  }

  static Future<TorrentMetadataResult?> _parseRqbit(HttpClient client, String baseUrl, String url) async {
    final req = await client.postUrl(Uri.parse('$baseUrl/torrents?overwrite=true'));
    req.headers.contentType = ContentType.text;
    req.write(url);
    final res = await req.close().timeout(const Duration(seconds: 25));
    if (res.statusCode < 200 || res.statusCode >= 300) return null;
    final map = jsonDecode(await res.transform(utf8.decoder).join()) as Map<String, dynamic>;
    final id = '${map['id'] ?? '0'}';
    final details = map['details'] is Map ? Map<String, dynamic>.from(map['details'] as Map) : const <String, dynamic>{};
    final rawFiles = details['files'] is List ? details['files'] as List : const [];
    final files = <TorrentFileItem>[];
    for (int i = 0; i < rawFiles.length; i++) {
      final f = rawFiles[i];
      if (f is! Map) continue;
      final nameParts = f['name'];
      final fullPath = nameParts is List ? nameParts.map((e) => '$e').join('/') : '${f['name'] ?? 'file_$i'}';
      final fileName = fullPath.split('/').last;
      files.add(TorrentFileItem(
        fileIndex: i,
        fileName: fileName.isNotEmpty ? fileName : 'file_$i',
        fileSize: (f['length'] as num?)?.toInt() ?? 0,
        subPath: fullPath,
      ));
    }
    return TorrentMetadataResult(
      torrentPath: id,
      multiFile: files.length > 1,
      fileCount: files.length,
      files: files,
    );
  }

  static String? extractInfoHashHex(String magnetUrl) {
    final m = RegExp(r'xt=urn:btih:([A-Za-z0-9]{32,40})', caseSensitive: false).firstMatch(magnetUrl);
    final raw = m?.group(1)?.trim() ?? '';
    if (RegExp(r'^[0-9a-fA-F]{40}$').hasMatch(raw)) {
      return raw.toLowerCase();
    }
    if (RegExp(r'^[A-Za-z2-7]{32}$').hasMatch(raw)) {
      const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
      var buffer = 0;
      var bitsLeft = 0;
      final out = <int>[];
      for (final ch in raw.toUpperCase().codeUnits) {
        final idx = alphabet.indexOf(String.fromCharCode(ch));
        if (idx < 0) return null;
        buffer = (buffer << 5) | idx;
        bitsLeft += 5;
        if (bitsLeft >= 8) {
          bitsLeft -= 8;
          out.add((buffer >> bitsLeft) & 0xFF);
        }
      }
      return out.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    }
    return null;
  }

  static Future<TorrentMetadataResult?> _parseTorrest(HttpClient client, String baseUrl, String url) async {
    final preHash = extractInfoHashHex(url);
    var infoHash = '';

    // 1. 若 Torrest 中已存在该种子且已有文件列表，直接秒开复用（避免重复 /add/magnet 触发 HTTP 500）
    if (preHash != null) {
      try {
        final fReq = await client.getUrl(Uri.parse('$baseUrl/torrents/$preHash/files')).timeout(const Duration(seconds: 2));
        final fRes = await fReq.close().timeout(const Duration(seconds: 2));
        if (fRes.statusCode == 200) {
          final decoded = jsonDecode(await fRes.transform(utf8.decoder).join());
          if (decoded is List && decoded.isNotEmpty) {
            return _buildTorrestMetadata(preHash, decoded);
          }
          infoHash = preHash;
        } else {
          await fRes.drain<void>();
        }
      } catch (_) {}
    }

    if (infoHash.isEmpty) {
      final addUri = Uri.parse('$baseUrl/add/magnet').replace(queryParameters: {'uri': url});
      final addReq = await client.getUrl(addUri).timeout(const Duration(seconds: 10));
      final addRes = await addReq.close().timeout(const Duration(seconds: 10));
      if (addRes.statusCode >= 200 && addRes.statusCode < 300) {
        final addMap = jsonDecode(await addRes.transform(utf8.decoder).join());
        infoHash = addMap is Map ? '${addMap['info_hash'] ?? addMap['infoHash'] ?? addMap['id'] ?? ''}'.trim() : '';
      } else {
        await addRes.drain<void>();
        // Torrest 遇到已存在但尚未拿到元数据的重复种子时 /add/magnet 会返回 HTTP 500，此时回落直查 preHash
        if (preHash != null) {
          infoHash = preHash;
        } else {
          return null;
        }
      }
    }
    if (infoHash.isEmpty) return null;

    var filesList = const <dynamic>[];
    for (int attempt = 0; attempt < 75; attempt++) {
      try {
        final fReq = await client.getUrl(Uri.parse('$baseUrl/torrents/$infoHash/files')).timeout(const Duration(seconds: 3));
        final fRes = await fReq.close().timeout(const Duration(seconds: 3));
        if (fRes.statusCode == 200) {
          final decoded = jsonDecode(await fRes.transform(utf8.decoder).join());
          if (decoded is List && decoded.isNotEmpty) {
            filesList = decoded;
            break;
          }
        } else {
          await fRes.drain<void>();
        }
      } catch (_) {}
      await Future.delayed(Duration(milliseconds: attempt < 15 ? 200 : 400));
    }

    return _buildTorrestMetadata(infoHash, filesList);
  }

  static TorrentMetadataResult _buildTorrestMetadata(String infoHash, List<dynamic> filesList) {
    final files = <TorrentFileItem>[];
    for (int i = 0; i < filesList.length; i++) {
      final f = filesList[i];
      if (f is! Map) continue;
      final subPath = '${f['path'] ?? f['name'] ?? 'file_$i'}';
      final fileName = '${f['name'] ?? subPath.split('/').last}'.trim();
      files.add(TorrentFileItem(
        fileIndex: (f['id'] as num?)?.toInt() ?? i,
        fileName: fileName.isNotEmpty ? fileName : 'file_$i',
        fileSize: (f['length'] as num?)?.toInt() ?? 0,
        subPath: subPath,
      ));
    }
    return TorrentMetadataResult(
      torrentPath: infoHash,
      multiFile: files.length > 1,
      fileCount: files.length,
      files: files,
    );
  }

  static Future<MagnetStreamResult?> startStreaming(
    HttpClient client,
    String baseUrl,
    MagnetDaemonFlavor flavor,
    String torrentPathOrUrl,
    int fileIndex,
  ) async {
    switch (flavor) {
      case MagnetDaemonFlavor.rqbit:
        try {
          final req = await client.postUrl(Uri.parse('$baseUrl/torrents/$torrentPathOrUrl/update_only_files'));
          req.headers.contentType = ContentType.json;
          req.write(jsonEncode({
            'only_files': [fileIndex]
          }));
          final res = await req.close().timeout(const Duration(seconds: 3));
          await res.drain<void>();
        } catch (e) {
          debugPrint('[HttpDaemonProtocolAdapter] rqbit update_only_files ignored: $e');
        }
        return MagnetStreamResult(
          taskId: torrentPathOrUrl,
          streamUrl: '$baseUrl/torrents/$torrentPathOrUrl/stream/$fileIndex',
          engineId: 'http_daemon',
        );
      case MagnetDaemonFlavor.torrest:
        // 预先激活目标文件 download (priority=4)，提升 Torrest P2P 分片抓取速率，同时保留 /serve 按需 Range 边下边播
        try {
          final dReq = await client
              .getUrl(Uri.parse('$baseUrl/torrents/$torrentPathOrUrl/files/$fileIndex/download'))
              .timeout(const Duration(milliseconds: 800));
          final dRes = await dReq.close().timeout(const Duration(milliseconds: 800));
          await dRes.drain<void>();
        } catch (_) {}
        return MagnetStreamResult(
          taskId: torrentPathOrUrl,
          streamUrl: '$baseUrl/torrents/$torrentPathOrUrl/files/$fileIndex/serve',
          engineId: 'http_daemon',
        );
      case MagnetDaemonFlavor.custom:
        final req = await client.postUrl(Uri.parse('$baseUrl/torrents/stream'));
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode({'url': torrentPathOrUrl, 'fileIndex': fileIndex}));
        final res = await req.close().timeout(const Duration(seconds: 5));
        if (res.statusCode != 200) return null;
        final map = jsonDecode(await res.transform(utf8.decoder).join()) as Map<String, dynamic>;
        return MagnetStreamResult(
          taskId: (map['taskId'] ?? '0').toString(),
          streamUrl: (map['streamUrl'] ?? '$baseUrl/torrents/0/stream').toString(),
          engineId: 'http_daemon',
        );
    }
  }

  static Future<MagnetTaskProgress> getTaskInfo(
    HttpClient client,
    String baseUrl,
    MagnetDaemonFlavor flavor,
    String taskId,
  ) async {
    final path = switch (flavor) {
      MagnetDaemonFlavor.rqbit => '/torrents/$taskId/stats/v1',
      MagnetDaemonFlavor.torrest => '/torrents/$taskId/status',
      MagnetDaemonFlavor.custom => '/torrents/$taskId/stats',
    };
    final req = await client.getUrl(Uri.parse('$baseUrl$path'));
    final res = await req.close().timeout(const Duration(seconds: 2));
    if (res.statusCode != 200) {
      await res.drain<void>();
      return const MagnetTaskProgress(status: 0, downloadSpeed: 0, downloadSize: 0, fileSize: 0);
    }
    final map = jsonDecode(await res.transform(utf8.decoder).join()) as Map<String, dynamic>;
    if (flavor == MagnetDaemonFlavor.rqbit) {
      final live = map['live'] is Map ? map['live'] as Map : const {};
      final dl = live['download_speed'] is Map ? (live['download_speed']['mbps'] as num?)?.toDouble() ?? 0.0 : 0.0;
      return MagnetTaskProgress(
        status: map['finished'] == true ? 2 : 1,
        downloadSpeed: (dl * 125000).round(),
        downloadSize: (map['progress_bytes'] as num?)?.toInt() ?? 0,
        fileSize: (map['total_bytes'] as num?)?.toInt() ?? 0,
      );
    }
    if (flavor == MagnetDaemonFlavor.torrest) {
      return MagnetTaskProgress(
        status: (map['state'] as num?)?.toInt() ?? 1,
        downloadSpeed: (map['download_rate'] as num?)?.toInt() ?? 0,
        downloadSize: (map['total_done'] as num?)?.toInt() ?? 0,
        fileSize: (map['total'] as num?)?.toInt() ?? 0,
      );
    }
    return MagnetTaskProgress(
      status: (map['status'] as num?)?.toInt() ?? 1,
      downloadSpeed: (map['downloadSpeed'] as num?)?.toInt() ?? 0,
      downloadSize: (map['downloadSize'] as num?)?.toInt() ?? 0,
      fileSize: (map['fileSize'] as num?)?.toInt() ?? 0,
    );
  }

  /// 针对 Torrest `/torrents/{hash}/files/{id}/serve` 在退出播放器时停止单文件后台下载（不删除种子文件列表）
  static Future<bool> stopTorrestFileByServeUrl(HttpClient client, String streamUrl) async {
    final uri = Uri.tryParse(streamUrl.trim());
    if (uri == null) return false;
    final m = RegExp(r'^/torrents/([^/]+)/files/(\d+)/serve/?$').firstMatch(uri.path);
    if (m == null) return false;
    final stopUri = uri.replace(path: '/torrents/${m.group(1)}/files/${m.group(2)}/stop', queryParameters: null);
    try {
      final req = await client.getUrl(stopUri).timeout(const Duration(seconds: 2));
      final res = await req.close().timeout(const Duration(seconds: 2));
      await res.drain<void>();
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> stopTask(HttpClient client, String baseUrl, MagnetDaemonFlavor flavor, String taskId) async {
    final uri = switch (flavor) {
      MagnetDaemonFlavor.rqbit => Uri.parse('$baseUrl/torrents/$taskId/forget'),
      MagnetDaemonFlavor.torrest => Uri.parse('$baseUrl/torrents/$taskId/remove?delete=true'),
      MagnetDaemonFlavor.custom => Uri.parse('$baseUrl/torrents/$taskId'),
    };
    final req = switch (flavor) {
      MagnetDaemonFlavor.rqbit => await client.postUrl(uri),
      MagnetDaemonFlavor.torrest => await client.getUrl(uri),
      MagnetDaemonFlavor.custom => await client.deleteUrl(uri),
    };
    final res = await req.close().timeout(const Duration(seconds: 3));
    await res.drain<void>();
    return res.statusCode >= 200 && res.statusCode < 300;
  }
}
