import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../../../domain/models/rule.dart';
import '../../database/app_database.dart';
import '../../engine/bridge/engine_filesystem_bridge.dart';
import '../../engine/sandbox/hiker_crypto_bridge.dart';
import 'rule_import_models.dart';
import 'rule_text_resolver.dart';

/// 聚阅子接口专属直通入库处理器 (对齐 PC 端台账 #123)
class JuyueDirectImporter {
  JuyueDirectImporter._();

  static Future<RuleImportResult?> importDirect({
    required String text,
    required String contentPart,
    required HikerRule motherRule,
    required String title,
  }) async {
    try {
      final parts = contentPart
          .split(RegExp(r'[￥¥]'))
          .map((p) => p.trim())
          .where((p) => p.isNotEmpty)
          .toList();
      String cipherPart = '';
      for (final part in parts) {
        if (part == '聚阅接口' || part == '聚阅' || part.length < 10) continue;
        final plain = HikerCryptoBridge.hikerAesDecode('Juyue', part);
        if (plain.isNotEmpty &&
            (plain.startsWith('http') ||
                plain.contains('云') ||
                plain.startsWith('[') ||
                plain.startsWith('{'))) {
          cipherPart = plain;
          break;
        }
      }
      if (cipherPart.isEmpty) return null;

      String payloadText = cipherPart;
      if (cipherPart.contains('云') ||
          cipherPart.contains('pasteme') ||
          cipherPart.contains('cmd.im') ||
          cipherPart.contains('netcut')) {
        final cloudContent =
            await RuleTextResolver.fetchCloudPasteRaw(cipherPart);
        if (cloudContent.isNotEmpty) payloadText = cloudContent;
      }

      String jsonStr = payloadText.trim();
      if (!jsonStr.startsWith('[') && !jsonStr.startsWith('{')) {
        for (final k in const ['SrcJu', 'Juyue']) {
          final dec = HikerCryptoBridge.hikerAesDecode(k, jsonStr);
          if (dec.isNotEmpty &&
              (dec.trim().startsWith('[') || dec.trim().startsWith('{'))) {
            jsonStr = dec.trim();
            break;
          }
        }
      }

      if (!jsonStr.startsWith('[') && !jsonStr.startsWith('{')) {
        try {
          final cleanB64 = jsonStr.replaceAll(RegExp(r'\s+'), '');
          final decompressed = gzip.decode(base64.decode(cleanB64));
          jsonStr = utf8.decode(decompressed, allowMalformed: true).trim();
        } catch (_) {}
      }

      if (!jsonStr.startsWith('[') && !jsonStr.startsWith('{')) return null;

      final dynamic decoded = jsonDecode(jsonStr);
      final List<dynamic> items = (decoded is List) ? decoded : [decoded];
      if (items.isEmpty) return null;

      _writeCacheBestEffort('hiker://files/_cache/Juyue/cloudimport.txt', text);

      final jkFile = EngineFileSystemBridge.resolveHikerFile(
          'hiker://files/rules/Src/Juyue/jiekou.json');
      final datalist = _readExistingJsonList(jkFile);

      int newCount = 0;
      for (final rawItem in items) {
        if (rawItem is! Map) continue;
        final item = Map<String, dynamic>.from(rawItem);
        if (item['name'] == null) continue;
        item['ilk'] ??= '3';
        item['id'] ??= '${DateTime.now().millisecondsSinceEpoch}_$newCount';

        final codeContent = item['extstr']?.toString() ??
            item['parse']?.toString() ??
            item['erparse']?.toString() ??
            item['content']?.toString() ??
            item['code']?.toString();

        if (codeContent != null && codeContent.trim().isNotEmpty) {
          if (item['url'] == null || item['url'].toString().trim().isEmpty) {
            item['url'] =
                'hiker://files/rules/Src/Juyue/jiekou/${item['id']}.txt';
          }
          _writeCacheBestEffort(item['url'].toString(), codeContent);
          item
            ..remove('extstr')
            ..remove('parse')
            ..remove('erparse')
            ..remove('content')
            ..remove('code');
        }
        item
          ..remove('oldid')
          ..remove('oldversion');

        final existingIdx = datalist.indexWhere(
          (d) =>
              d is Map &&
              (d['id']?.toString() == item['id']?.toString() ||
                  d['name']?.toString() == item['name']?.toString()),
        );
        if (existingIdx >= 0) {
          datalist[existingIdx] = item;
        } else {
          datalist.add(item);
          newCount++;
        }
      }

      final newJkContent = jsonEncode(datalist);
      if (jkFile != null) {
        jkFile.parent.createSync(recursive: true);
        jkFile.writeAsStringSync(newJkContent);
      }
      _writeCacheBestEffort(
          'hiker://files/rules/Src/Ju/jiekou.json', newJkContent);

      for (final ruleTitle in [motherRule.title, '聚阅', '聚阅√']) {
        await AppDatabase.instance.putVar(
            '$ruleTitle@hiker://files/rules/Src/Juyue/jiekou.json',
            newJkContent);
        await AppDatabase.instance.putVar(
            '$ruleTitle@hiker://files/rules/Src/Ju/jiekou.json', newJkContent);
        await AppDatabase.instance
            .putVar('storage0:my:$ruleTitle:jkdatalist', newJkContent);
        await AppDatabase.instance.putVar('my:$ruleTitle:切源时间',
            DateTime.now().millisecondsSinceEpoch.toString());
        await AppDatabase.instance
            .deleteVar('storage0:my:$ruleTitle:SrcJu_nosousuolist');
      }

      await _activateFirstSource(motherRule, datalist);
      await _cleanLegacyOrphanRules();

      return RuleImportResult(
        success: true,
        rules: [motherRule],
        message:
            '成功导入「$title」到单体「${motherRule.title}」！共入库 ${items.length} 条站源，可在聚阅内直接切源浏览。',
      );
    } catch (e) {
      debugPrint('[RuleImportService] 聚阅直通入库异常: $e');
      return null;
    }
  }

  static void _writeCacheBestEffort(String virtualPath, String content) {
    try {
      final f = EngineFileSystemBridge.resolveHikerFile(virtualPath);
      if (f != null) {
        f.parent.createSync(recursive: true);
        f.writeAsStringSync(content);
      }
    } catch (_) {}
  }

  static List<dynamic> _readExistingJsonList(File? file) {
    if (file == null || !file.existsSync()) return [];
    try {
      final raw = file.readAsStringSync().trim();
      if (raw.isNotEmpty) {
        final parsed = jsonDecode(raw);
        if (parsed is List) return parsed;
      }
    } catch (_) {}
    return [];
  }

  static Future<void> _activateFirstSource(
    HikerRule motherRule,
    List<dynamic> datalist,
  ) async {
    try {
      final cfgFile = EngineFileSystemBridge.resolveHikerFile(
          'hiker://files/rules/Src/Juyue/config.json');
      Map<String, dynamic> juConfig = {};
      if (cfgFile != null && cfgFile.existsSync()) {
        try {
          final raw = cfgFile.readAsStringSync().trim();
          if (raw.isNotEmpty) {
            juConfig = jsonDecode(raw) as Map<String, dynamic>;
          }
        } catch (_) {}
      }
      if (datalist.isEmpty) return;

      final first = Map<String, dynamic>.from(datalist.first as Map);
      final groupName =
          first['type']?.toString().isNotEmpty == true
              ? first['type'].toString()
              : '小说';
      juConfig['homeGroup'] = groupName;
      final homeSourceS = (juConfig['homeSourceS'] is Map)
          ? Map<String, dynamic>.from(juConfig['homeSourceS'] as Map)
          : <String, dynamic>{};
      homeSourceS[groupName] = {
        'id': first['id']?.toString() ?? '',
        'name': first['name']?.toString() ?? '',
      };
      juConfig['homeSourceS'] = homeSourceS;

      final cfgContent = jsonEncode(juConfig);
      if (cfgFile != null) {
        cfgFile.parent.createSync(recursive: true);
        cfgFile.writeAsStringSync(cfgContent);
      }
      _writeCacheBestEffort(
          'hiker://files/rules/Src/Ju/config.json', cfgContent);
      for (final ruleTitle in [motherRule.title, '聚阅', '聚阅√']) {
        await AppDatabase.instance.putVar(
            '$ruleTitle@hiker://files/rules/Src/Juyue/config.json', cfgContent);
        await AppDatabase.instance.putVar(
            '$ruleTitle@hiker://files/rules/Src/Ju/config.json', cfgContent);
      }
    } catch (cfgErr) {
      debugPrint('[RuleImportService] 聚阅主配置更新 notice: $cfgErr');
    }
  }

  static Future<void> _cleanLegacyOrphanRules() async {
    try {
      final existingRules = await AppDatabase.instance.getAllRules();
      for (final r in existingRules) {
        if (r.title.startsWith('聚阅 · ') && r.group == '聚阅') {
          await AppDatabase.instance.deleteRule(r.id);
        }
      }
    } catch (cleanErr) {
      debugPrint('[RuleImportService] 清理历史聚阅碎片规则 notice: $cleanErr');
    }
  }
}
