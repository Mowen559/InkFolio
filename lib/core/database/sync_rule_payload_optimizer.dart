import 'dart:convert';
import 'package:crypto/crypto.dart';

/// 多端同步规则载荷瘦身与内容指纹计算器
///
/// 1. 导出快照/增量包时，对非 DeepApp 普通海阔规则剥离冗余 `source_json`，避免双倍占用同步带宽；
/// 2. 计算跨端一致的 `content_hash`（SHA-256 前 16 位），供对端合并时跳过内容未变更的规则写入。
class SyncRulePayloadOptimizer {
  SyncRulePayloadOptimizer._();

  static String computeRuleHash(Map<String, dynamic> row) {
    final group = (row['rule_group'] ?? row['group_name'] ?? row['group_lpcolumn'] ?? '默认').toString();
    final searchFind = (row['search_find'] ?? row['searchFind'] ?? '').toString();
    final preRule = (row['preRule'] ?? row['prerule'] ?? '').toString();
    final raw = [
      row['title']?.toString() ?? '',
      row['version']?.toString() ?? '',
      row['url']?.toString() ?? '',
      row['find_rule']?.toString() ?? '',
      searchFind,
      row['detail_find_rule']?.toString() ?? '',
      row['sdetail_find_rule']?.toString() ?? '',
      preRule,
      row['pages']?.toString() ?? '',
      group,
      row['icon']?.toString() ?? '',
    ].join('\u0001');
    return sha256.convert(utf8.encode(raw)).toString().substring(0, 16);
  }

  static Map<String, dynamic> compactOutgoingRule(
    Map<String, dynamic> raw, {
    bool includeLegacyAliases = false,
  }) {
    final out = Map<String, dynamic>.from(raw);
    final typeStr = (out['type'] ?? '').toString().trim().toLowerCase();
    final urlStr = (out['url'] ?? '').toString().trim().toLowerCase();
    final isDeepApp = typeStr == 'deep_app' || urlStr.startsWith('deepapp://');
    if (!isDeepApp) {
      out.remove('source_json');
      out.remove('sourceJson');
    }
    if (includeLegacyAliases) {
      out['group_name'] = out['rule_group'] ?? out['group_name'] ?? '默认';
      out['prerule'] = out['preRule'] ?? out['prerule'] ?? '';
    }
    out['content_hash'] = computeRuleHash(out);
    return out;
  }
}
