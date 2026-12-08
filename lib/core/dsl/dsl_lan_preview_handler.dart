import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../../domain/dsl/deep_page_models.dart';

class DslLanPreviewSession {
  final DeepAppPackage package;
  final String? authoringRunId;
  final int? authoringRevision;
  final String? authoringContentHash;
  final Map<String, dynamic> rawPackageJson;
  final String packageHash;
  final String senderName;
  final int receivedAtMs;

  const DslLanPreviewSession({
    required this.package,
    this.authoringRunId,
    this.authoringRevision,
    this.authoringContentHash,
    required this.rawPackageJson,
    required this.packageHash,
    required this.senderName,
    required this.receivedAtMs,
  });
}

/// 接收来自 Electron Studio 的 DEEPCLOUD_LAN_V1 dsl_preview 热推载荷
class DslLanPreviewHandler {
  static final ValueNotifier<DslLanPreviewSession?> latestSession = ValueNotifier<DslLanPreviewSession?>(null);

  static void Function(DslLanPreviewSession session)? onPreviewPushed;
  static int previewConsumers = 0;

  static Future<bool> tryHandle(HttpRequest request, String receiverName) async {
    if (request.method != 'POST' || request.uri.path != '/api/lan/dsl-preview') {
      return false;
    }

    try {
      final body = await utf8.decoder.bind(request).join();
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic> || decoded['package'] is! Map) {
        request.response.statusCode = HttpStatus.badRequest;
        await _sendJson(request, {'code': 400, 'ok': false, 'error': 'missing package'});
        return true;
      }

      final pkgJson = Map<String, dynamic>.from(decoded['package'] as Map);
      if (!DeepAppPackage.isValidJson(pkgJson)) {
        request.response.statusCode = HttpStatus.badRequest;
        await _sendJson(request, {'code': 400, 'ok': false, 'error': 'invalid DeepPage DSL v1 schema'});
        return true;
      }

      final parsedPkg = DeepAppPackage.fromJson(pkgJson);
      final session = DslLanPreviewSession(
        package: parsedPkg,
        rawPackageJson: pkgJson,
        packageHash: decoded['packageHash']?.toString() ?? '',
        senderName: decoded['senderName']?.toString() ?? 'Electron Studio',
        receivedAtMs: DateTime.now().millisecondsSinceEpoch,
      );

      latestSession.value = session;
      onPreviewPushed?.call(session);

      await _sendJson(request, {
        'code': 200,
        'ok': true,
        'receiverName': receiverName,
        'packageHash': session.packageHash,
      });
    } catch (e) {
      request.response.statusCode = HttpStatus.internalServerError;
      await _sendJson(request, {'code': 500, 'ok': false, 'error': e.toString()});
    }
    return true;
  }

  static Future<void> _sendJson(HttpRequest request, Map<String, dynamic> data) async {
    final bytes = utf8.encode(jsonEncode(data));
    request.response.headers.contentType = ContentType.json;
    request.response.contentLength = bytes.length;
    request.response.add(bytes);
    await request.response.close();
  }
}
