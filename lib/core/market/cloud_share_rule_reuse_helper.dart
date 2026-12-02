import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import '../../domain/models/rule.dart';
import '../database/app_database.dart';
import 'cloud_share_drive_service.dart';

enum CloudShareReuseStatus {
  reusedExisting,
  refreshedExpired,
  repairedAndReused,
  uploadedNew,
}

class CloudShareResolutionResult {
  final CloudShareFileEntry entry;
  final CloudShareReuseStatus status;

  const CloudShareResolutionResult({
    required this.entry,
    required this.status,
  });
}

/// 规则云空间分享前的全量水合、空壳防呆与口令复用/过期续期协调器
class CloudShareRuleReuseHelper {
  CloudShareRuleReuseHelper._();

  @visibleForTesting
  static Future<HikerRule?> Function(String id)? testRuleByIdLoader;
  @visibleForTesting
  static Future<HikerRule?> Function(String title)? testRuleByTitleLoader;

  /// 判断规则是否已经具备可执行的脚本/子页面/真实地址载荷（非轻元数据空壳）
  static bool hasExecutablePayload(HikerRule rule) {
    if (rule.isDeepApp) {
      return (rule.sourceJson ?? '').trim().isNotEmpty;
    }
    for (final v in [
      rule.findRule,
      rule.searchFind,
      rule.detailFindRule,
      rule.sdetailFindRule,
      rule.preRule,
      rule.classUrl,
    ]) {
      if (v != null && v.trim().isNotEmpty) return true;
    }
    final pages = (rule.pages ?? '').trim();
    if (pages.isNotEmpty && pages != '[]' && pages.toLowerCase() != 'null') {
      return true;
    }
    final url = rule.url.trim();
    return url.isNotEmpty && !url.toLowerCase().startsWith('hiker://empty');
  }

  /// 若传入规则为列表轻元数据摘要，自动按 ID/标题从本地数据库加载完整脚本与子页面字段
  static Future<HikerRule> hydrateRuleIfNeeded(HikerRule rule) async {
    if (hasExecutablePayload(rule)) return rule;
    if (rule.id.trim().isNotEmpty) {
      final loaded = testRuleByIdLoader != null
          ? await testRuleByIdLoader!(rule.id)
          : await AppDatabase.instance.getRuleById(rule.id);
      if (loaded != null && hasExecutablePayload(loaded)) {
        return loaded;
      }
    }
    if (rule.title.trim().isNotEmpty) {
      final byTitle = testRuleByTitleLoader != null
          ? await testRuleByTitleLoader!(rule.title)
          : await AppDatabase.instance.getRuleByTitle(rule.title);
      if (byTitle != null && hasExecutablePayload(byTitle)) {
        return byTitle;
      }
    }
    return rule;
  }

  /// 计算与后端 `CloudRulePayloadCodec` 一致的规范化 appId
  static String computeCanonicalAppId(HikerRule rule) {
    if (rule.isDeepApp) {
      final raw = (rule.sourceJson ?? '').trim();
      if (raw.isNotEmpty) {
        try {
          final root = jsonDecode(raw);
          if (root is Map) {
            final deepApp = root['deepApp'] is Map ? root['deepApp'] as Map : root;
            final appMeta = deepApp['app'] is Map ? deepApp['app'] as Map : null;
            for (final candidate in [
              appMeta?['id'],
              deepApp['id'],
              deepApp['appId'],
              root['id'],
            ]) {
              final s = candidate?.toString().trim() ?? '';
              if (s.isNotEmpty) {
                return s.length <= 128 ? s : s.substring(0, 128);
              }
            }
          }
        } catch (_) {}
      }
    }
    final title = rule.title.trim().isNotEmpty ? rule.title.trim() : '海阔规则';
    final hex = sha256.convert(utf8.encode(title)).toString().substring(0, 16);
    return 'hiker:$hex';
  }

  /// 从云空间文件列表中匹配同一规则已有分享条目（优先未过期）
  static CloudShareFileEntry? findMatchingEntry(
    List<CloudShareFileEntry> files, {
    required HikerRule rule,
  }) {
    final targetAppId = computeCanonicalAppId(rule);
    final targetTitle = rule.title.trim();
    final matches = files.where((f) {
      if (f.fileType != 'NATIVE_RULE') return false;
      if ((f.appId ?? '').isNotEmpty && f.appId == targetAppId) return true;
      return (f.appId ?? '').isEmpty && f.title.trim() == targetTitle;
    }).toList();
    if (matches.isEmpty) return null;
    for (final m in matches) {
      if (!m.expired) return m;
    }
    return matches.first;
  }

  /// 解析已有分享口令（未过期直接复用，已过期自动刷新口令/有效期，残缺旧壳自动修补），仅首次分享时触发上传
  static Future<CloudShareResolutionResult?> shareOrReuseRule(
    HikerRule rule, {
    CloudShareDriveSummary? cachedDrive,
    required Future<CloudShareDriveSummary> Function() loadDrive,
    required Future<({String? password, int? expireDays})?> Function(String title) promptUploadOptions,
    required Future<CloudShareFileEntry> Function(HikerRule fullRule, {String? password, int? expireDays})
        uploadRule,
    required Future<CloudShareFileEntry> Function(int id, HikerRule fullRule) replaceRule,
    required Future<CloudShareFileEntry> Function(int id) resetCode,
  }) async {
    final fullRule = await hydrateRuleIfNeeded(rule);
    if (!hasExecutablePayload(fullRule)) {
      throw Exception('规则「${fullRule.title}」缺少可执行脚本或子页面内容，已阻止空壳上传');
    }

    final drive = cachedDrive ?? await loadDrive();
    final existing = findMatchingEntry(drive.files, rule: fullRule);
    if (existing != null) {
      final localJson = CloudShareDriveService.extractRulePayloadJson(fullRule);
      final localBytes = utf8.encode(localJson).length;
      final isBrokenCloudShell = existing.rawSizeBytes < 1024 &&
          localBytes >= 2048 &&
          localBytes > existing.rawSizeBytes * 2;

      var current = existing;
      var repaired = false;
      if (isBrokenCloudShell) {
        current = await replaceRule(current.id, fullRule);
        repaired = true;
      }
      if (current.expired) {
        final refreshed = await resetCode(current.id);
        return CloudShareResolutionResult(
          entry: refreshed,
          status: CloudShareReuseStatus.refreshedExpired,
        );
      }
      return CloudShareResolutionResult(
        entry: current,
        status: repaired ? CloudShareReuseStatus.repairedAndReused : CloudShareReuseStatus.reusedExisting,
      );
    }

    final opts = await promptUploadOptions(fullRule.title);
    if (opts == null) return null;
    final uploaded = await uploadRule(
      fullRule,
      password: opts.password,
      expireDays: opts.expireDays,
    );
    return CloudShareResolutionResult(
      entry: uploaded,
      status: CloudShareReuseStatus.uploadedNew,
    );
  }
}
