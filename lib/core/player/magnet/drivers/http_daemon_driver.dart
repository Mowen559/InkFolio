import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../magnet_driver.dart';
import '../magnet_models.dart';

/// 通用现代开源 HTTP 守护进程驱动 (HttpDaemonEngineDriver)
///
/// 适配 librqbit (Rust)、Torrest (C++/libtorrent)、anacrolix/torrent (Go) 等
/// 在本地或局域网运行的标准边下边播守护进程。
/// 具备全平台跨端能力（Windows、macOS、Linux、Android、TV 盒子通用）。
class HttpDaemonEngineDriver implements MagnetStreamingEngineDriver {
  String baseUrl;
  final HttpClient _client = HttpClient()..connectionTimeout = const Duration(seconds: 3);

  HttpDaemonEngineDriver({
    this.baseUrl = 'http://127.0.0.1:3030',
  });

  @override
  String get id => 'http_daemon';

  @override
  String get name => '通用开源守护进程 (librqbit / Torrest)';

  @override
  String get description => '基于 Rust/Go/C++ 开源现代 BT 栈，全平台通用，纯白盒极速并发，支持顺序分片边下边播';

  @override
  bool get isSupported => true; // 全平台通用

  @override
  Future<bool> isAvailable() async {
    try {
      final uri = Uri.parse('$baseUrl/health').replace(port: Uri.parse(baseUrl).port);
      final req = await _client.getUrl(uri).timeout(const Duration(seconds: 2));
      final res = await req.close();
      return res.statusCode >= 200 && res.statusCode < 400;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> init() async {
    return true;
  }

  @override
  Future<TorrentMetadataResult?> parseMagnet(String url) async {
    try {
      final uri = Uri.parse('$baseUrl/torrents/inspect');
      final req = await _client.postUrl(uri);
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode({'url': url}));
      final res = await req.close().timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        final bodyStr = await res.transform(utf8.decoder).join();
        final map = jsonDecode(bodyStr) as Map<String, dynamic>;
        return TorrentMetadataResult.fromMap(map);
      }
    } catch (e) {
      debugPrint('[HttpDaemonEngineDriver] parseMagnet error: $e');
    }
    return null;
  }

  @override
  Future<MagnetStreamResult?> startStreaming(String torrentPathOrUrl, int fileIndex) async {
    try {
      final uri = Uri.parse('$baseUrl/torrents/stream');
      final req = await _client.postUrl(uri);
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode({
        'url': torrentPathOrUrl,
        'fileIndex': fileIndex,
      }));
      final res = await req.close().timeout(const Duration(seconds: 5));
      if (res.statusCode == 200) {
        final bodyStr = await res.transform(utf8.decoder).join();
        final map = jsonDecode(bodyStr) as Map<String, dynamic>;
        return MagnetStreamResult(
          taskId: (map['taskId'] ?? '0').toString(),
          streamUrl: (map['streamUrl'] ?? '$baseUrl/torrents/0/stream').toString(),
          engineId: id,
        );
      }
    } catch (e) {
      debugPrint('[HttpDaemonEngineDriver] startStreaming error: $e');
    }
    return null;
  }

  @override
  Future<MagnetTaskProgress> getTaskInfo(String taskId, {int? fileIndex}) async {
    try {
      final uri = Uri.parse('$baseUrl/torrents/$taskId/stats');
      final req = await _client.getUrl(uri);
      final res = await req.close().timeout(const Duration(seconds: 2));
      if (res.statusCode == 200) {
        final bodyStr = await res.transform(utf8.decoder).join();
        final map = jsonDecode(bodyStr) as Map<String, dynamic>;
        return MagnetTaskProgress(
          status: (map['status'] as num?)?.toInt() ?? 1,
          downloadSpeed: (map['downloadSpeed'] as num?)?.toInt() ?? 0,
          downloadSize: (map['downloadSize'] as num?)?.toInt() ?? 0,
          fileSize: (map['fileSize'] as num?)?.toInt() ?? 0,
        );
      }
    } catch (_) {}
    return const MagnetTaskProgress(status: 0, downloadSpeed: 0, downloadSize: 0, fileSize: 0);
  }

  @override
  Future<bool> stopTask(String taskId) async {
    if (taskId.isEmpty || taskId == '-1') return true;
    try {
      final uri = Uri.parse('$baseUrl/torrents/$taskId');
      final req = await _client.deleteUrl(uri);
      final res = await req.close().timeout(const Duration(seconds: 3));
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (e) {
      debugPrint('[HttpDaemonEngineDriver] stopTask error: $e');
      return true;
    }
  }

  @override
  Future<void> dispose() async {
    _client.close(force: true);
  }
}
