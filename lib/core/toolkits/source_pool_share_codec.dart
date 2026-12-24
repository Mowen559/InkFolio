import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import '../market/rule_cloud_paste_resolver.dart';
import '../market/rule_share_service.dart';
import 'dsl_resource_pack_store.dart';
import 'dsl_resource_source_store.dart';
import 'file_json_source_adapter.dart';
import 'toolkit_models.dart';

class SourcePoolShortShareResult {
  final String command;
  final bool isCloudShort;
  final String? cloudToken;

  const SourcePoolShortShareResult({
    required this.command,
    required this.isCloudShort,
    this.cloudToken,
  });
}

class DecodedSourceSharePayload {
  final String kind; // source-pool | resource-pack | adapter-sources
  final List<DslResourcePack> packs;
  final List<ToolkitResourceEntry> entries;
  final String adapterAppId;
  final List<Map<String, dynamic>> adapterItems;

  const DecodedSourceSharePayload({
    required this.kind,
    this.packs = const [],
    this.entries = const [],
    this.adapterAppId = '',
    this.adapterItems = const [],
  });
}

class SourceShareImportResult {
  final bool ok;
  final String kind;
  final int importedPacks;
  final int importedEntries;
  final int importedAdapterItems;
  final String message;

  const SourceShareImportResult({
    required this.ok,
    this.kind = '',
    this.importedPacks = 0,
    this.importedEntries = 0,
    this.importedAdapterItems = 0,
    required this.message,
  });
}

/// 源管理批量脱敏导出、通道 A（PasteMe 云6oooole / cmd.im 云5oooole）短口令生成与回导合并中枢
class SourcePoolShareCodec {
  SourcePoolShareCodec._();

  static const String sourcePoolType = 'deepcloud-source-pool';
  static const String resourcePackType = 'deepcloud-resource-pack';
  static const String adapterSourcesType = 'deepcloud-adapter-sources';
  static const String tokenMarker = '￥source_pool_v1￥';

  static String encodeSourcePoolJson(
    List<ToolkitResourceEntry> entries, {
    List<DslResourcePack> packs = const [],
    bool redactSecret = true,
  }) {
    final usedPackIds = entries.map((e) => e.packId.trim()).where((s) => s.isNotEmpty).toSet();
    final scopedPacks = packs.where((p) => usedPackIds.contains(p.id)).toList(growable: false);
    final sanitizedItems = entries.map((e) {
      final map = e.toJson(redactSecret: redactSecret);
      if (redactSecret) {
        map['secret'] = '';
        map['username'] = '';
        map['remoteUserId'] = '';
      }
      return map;
    }).toList(growable: false);
    return const JsonEncoder.withIndent('  ').convert({
      'type': sourcePoolType,
      'version': 1,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'packs': scopedPacks.map((p) => p.toJson()).toList(growable: false),
      'items': sanitizedItems,
    });
  }

  static String encodeAdapterSourcesJson({
    required String appId,
    required String title,
    required List<Map<String, dynamic>> items,
  }) {
    return const JsonEncoder.withIndent('  ').convert({
      'type': adapterSourcesType,
      'version': 1,
      'appId': appId,
      'title': title,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'items': items,
    });
  }

  static String buildOfflineCommand(String title, String jsonPayload) {
    final safeTitle = title.trim().isNotEmpty ? title.trim() : '源集合';
    final b64 = base64Encode(utf8.encode(jsonPayload));
    return '墨海源分享【$safeTitle】${tokenMarker}base64://$b64';
  }

  /// 生成通道 A 短口令（PasteMe 云6oooole 主选 -> cmd.im 云5oooole 备选），失败自动降级离线长口令。
  static Future<SourcePoolShortShareResult> generateShortCommand({
    required String title,
    required int itemCount,
    required String jsonPayload,
    @visibleForTesting Dio? customDio,
  }) async {
    final safeTitle = title.trim().isNotEmpty ? title.trim() : '源集合';
    final offlineCmd = buildOfflineCommand(safeTitle, jsonPayload);
    final token = await RuleShareService.instance.uploadTextPaste(
      offlineCmd,
      customDio: customDio,
    );
    if (token.isNotEmpty) {
      return SourcePoolShortShareResult(
        command: '$token\n源集合：$safeTitle（$itemCount 条）',
        isCloudShort: true,
        cloudToken: token,
      );
    }
    return SourcePoolShortShareResult(
      command: offlineCmd,
      isCloudShort: false,
    );
  }

  static bool looksLikeSourceShareText(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return false;
    return t.contains(tokenMarker) ||
        t.contains('"$sourcePoolType"') ||
        t.contains('"$resourcePackType"') ||
        t.contains('"$adapterSourcesType"');
  }

  static DecodedSourceSharePayload decodeSourceShareText(String raw) {
    var text = raw.trim();
    if (text.isEmpty) throw const FormatException('导入内容为空');

    final markerIdx = text.indexOf(tokenMarker);
    if (markerIdx >= 0) {
      var tail = text.substring(markerIdx + tokenMarker.length).trim();
      final lineEnd = tail.indexOf(RegExp(r'[\r\n\s]'));
      if (lineEnd > 0) tail = tail.substring(0, lineEnd);
      if (tail.toLowerCase().startsWith('base64://')) {
        tail = tail.substring('base64://'.length);
      }
      text = utf8.decode(base64Decode(tail.trim()));
    }

    final decoded = jsonDecode(text);
    if (decoded is! Map) throw const FormatException('源分享格式无效（需为 JSON 对象）');
    final map = Map<String, dynamic>.from(decoded);
    final type = '${map['type'] ?? ''}'.trim();

    if (type == sourcePoolType) {
      final rawPacks = map['packs'] is List ? map['packs'] as List : const [];
      final rawItems = map['items'] is List ? map['items'] as List : const [];
      return DecodedSourceSharePayload(
        kind: 'source-pool',
        packs: rawPacks.whereType<Map>().map((e) => DslResourcePack.fromJson(Map<String, dynamic>.from(e))).where((p) => p.id.isNotEmpty).toList(),
        entries: rawItems.whereType<Map>().map((e) => ToolkitResourceEntry.fromJson(Map<String, dynamic>.from(e))).where((e) => e.id.isNotEmpty).toList(),
      );
    }

    if (type == resourcePackType) {
      final pack = map['pack'] is Map ? DslResourcePack.fromJson(Map<String, dynamic>.from(map['pack'] as Map)) : null;
      final rawItems = map['items'] is List ? map['items'] as List : const [];
      return DecodedSourceSharePayload(
        kind: 'resource-pack',
        packs: pack != null && pack.id.isNotEmpty ? [pack] : const [],
        entries: rawItems.whereType<Map>().map((e) => ToolkitResourceEntry.fromJson(Map<String, dynamic>.from(e))).where((e) => e.id.isNotEmpty).toList(),
      );
    }

    if (type == adapterSourcesType) {
      final rawItems = map['items'] is List ? map['items'] as List : const [];
      return DecodedSourceSharePayload(
        kind: 'adapter-sources',
        adapterAppId: '${map['appId'] ?? ''}'.trim(),
        adapterItems: rawItems.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList(),
      );
    }

    throw FormatException('未识别的源分享类型: ${type.isEmpty ? "缺失 type 字段" : type}');
  }

  static Future<SourceShareImportResult?> tryImportPlazaSourceShare(String rawInput) async {
    final content = rawInput.trim();
    if (content.isEmpty) return null;
    if (looksLikeSourceShareText(content)) {
      return importFromText(content);
    }
    if (RuleCloudPasteResolver.anyCloudShortReg.hasMatch(content)) {
      try {
        final fetched = await RuleCloudPasteResolver.fetchCloudPasteContent(content);
        if (fetched != null && looksLikeSourceShareText(fetched)) {
          return importFromText(fetched);
        }
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  /// 回导 JSON / 离线口令 / 云剪贴板短口令（自动保留本机已有非空凭据不被脱敏空值覆盖）。
  static Future<SourceShareImportResult> importFromText(
    String rawInput, {
    FileJsonSourceStoreAdapter? adapterOverride,
  }) async {
    var content = rawInput.trim();
    if (content.isEmpty) {
      return const SourceShareImportResult(ok: false, message: '请输入分享口令或 JSON 内容');
    }
    if (!looksLikeSourceShareText(content) && RuleCloudPasteResolver.anyCloudShortReg.hasMatch(content)) {
      final fetched = await RuleCloudPasteResolver.fetchCloudPasteContent(content);
      if (fetched == null || fetched.trim().isEmpty) {
        return const SourceShareImportResult(ok: false, message: '未能从云剪贴板拉取到有效内容，请检查口令或网络');
      }
      content = fetched.trim();
    }

    final DecodedSourceSharePayload payload;
    try {
      payload = decodeSourceShareText(content);
    } catch (e) {
      return SourceShareImportResult(ok: false, message: '解析失败: $e');
    }

    if (payload.kind == 'adapter-sources') {
      if (adapterOverride == null) {
        return const SourceShareImportResult(ok: false, kind: 'adapter-sources', message: '这是集合型私有规则包，请切换到对应小程序的「导入 JSON」导入');
      }
      if (payload.adapterItems.isEmpty) {
        return const SourceShareImportResult(ok: false, kind: 'adapter-sources', message: '分享包中未包含有效规则条目');
      }
      await adapterOverride.importRawJson(jsonEncode(payload.adapterItems));
      return SourceShareImportResult(
        ok: true,
        kind: 'adapter-sources',
        importedAdapterItems: payload.adapterItems.length,
        message: '已导入 ${payload.adapterItems.length} 条规则',
      );
    }

    for (final pack in payload.packs) {
      await DslResourcePackStore.upsert(pack);
    }
    final existingById = {
      for (final e in await DslResourceSourceStore.loadAll()) e.id: e,
    };
    final mergedEntries = payload.entries.map((incoming) {
      final existing = existingById[incoming.id];
      if (existing == null) return incoming;
      return incoming.copyWith(
        secret: incoming.secret.isEmpty ? existing.secret : incoming.secret,
        username: incoming.username.isEmpty ? existing.username : incoming.username,
        remoteUserId: incoming.remoteUserId.isEmpty ? existing.remoteUserId : incoming.remoteUserId,
        scriptCode: incoming.scriptCode.isEmpty ? existing.scriptCode : incoming.scriptCode,
      );
    }).toList(growable: false);

    if (mergedEntries.isNotEmpty) {
      await DslResourceSourceStore.upsertAll(mergedEntries);
    }
    return SourceShareImportResult(
      ok: mergedEntries.isNotEmpty || payload.packs.isNotEmpty,
      kind: payload.kind,
      importedPacks: payload.packs.length,
      importedEntries: mergedEntries.length,
      message: '已导入 ${mergedEntries.length} 条源${payload.packs.isNotEmpty ? "（含 ${payload.packs.length} 个订阅包）" : ""}',
    );
  }

  static Future<String?> exportToJsonFile({
    required String suggestedFileName,
    required String jsonPayload,
  }) async {
    final safeName = suggestedFileName.replaceAll(RegExp(r'[\\/:*?"<>|]+'), '_');
    final fileName = safeName.toLowerCase().endsWith('.json') ? safeName : '$safeName.json';
    final bytes = Uint8List.fromList(utf8.encode(jsonPayload));
    final savedPath = await FilePicker.saveFile(
      dialogTitle: '导出源配置 (.json)',
      fileName: fileName,
      type: FileType.custom,
      allowedExtensions: const ['json'],
      bytes: bytes,
    );
    if (savedPath == null || savedPath.trim().isEmpty) return null;
    if (!kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux)) {
      final target = savedPath.toLowerCase().endsWith('.json') ? savedPath : '$savedPath.json';
      await File(target).writeAsBytes(bytes, flush: true);
      return target;
    }
    return savedPath;
  }
}
