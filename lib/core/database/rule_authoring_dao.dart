import 'dart:convert';
import 'package:sqflite/sqflite.dart';
import '../../domain/models/rule.dart';
import '../rules/authoring/rule_content.dart';
import '../rules/authoring/rule_editable.dart';
import '../rules/authoring/rule_commit_repository.dart';
import 'rule_batch_upsert_helper.dart';
import 'sync_tombstone_helper.dart';
import 'variable_dao.dart';

typedef AuthoringDbRunner = Future<T> Function<T>(
    Future<T> Function(Database db) action);

/// 规则、DeepApp 包与提交回执使用同一 SQLite 事务。
class RuleAuthoringDao implements RuleCommitRepository {
  final AuthoringDbRunner withDb;
  final Future<void> Function(HikerRule, Map<String, dynamic>?) onRefresh;
  final DateTime Function() now;
  final Future<void> Function(Transaction)? afterRuleWrite;
  static const table = 'hk_rule_authoring_commits';
  static const packagesKey = 'sys_deep_dsl_apps_v1';
  RuleAuthoringDao(
      {required this.withDb,
      required this.onRefresh,
      DateTime Function()? clock,
      this.afterRuleWrite})
      : now = clock ?? DateTime.now;

  Future<void> _ensure(Database db) => db.execute(
      'CREATE TABLE IF NOT EXISTS $table (commit_key TEXT PRIMARY KEY, signature TEXT NOT NULL, receipt TEXT NOT NULL, created_at INTEGER NOT NULL)');
  bool _expired(Map<String, Object?> row) =>
      now().millisecondsSinceEpoch - (row['created_at'] as num).toInt() >
      86400000;
  @override
  Future<CommitOutcome> commit(RuleCommit input) => withDb((db) async {
        await _ensure(db);
        return db.transaction((tx) async {
          final saved = await tx.query(table,
              where: 'commit_key = ?', whereArgs: [input.key], limit: 1);
          if (saved.isNotEmpty) {
            if (_expired(saved.first)) {
              throw const AuthoringFailure(
                  'RECEIPT_EXPIRED', '提交回执已过期，请先读取当前规则');
            }
            if (saved.first['signature'] != input.signature) {
              throw const AuthoringFailure(
                  'IDEMPOTENCY_CONFLICT', '同幂等键不能提交不同内容');
            }
            return CommitOutcome(
                Map<String, dynamic>.from(
                    jsonDecode(saved.first['receipt'] as String) as Map),
                false);
          }
          if (input.targetId != null) {
            final rows = await tx.query('hk_rules',
                where: 'id = ?', whereArgs: [input.targetId], limit: 1);
            if (rows.isEmpty) {
              throw const AuthoringFailure('TARGET_NOT_FOUND', '更新目标不存在，请重新读取');
            }
            final existing = HikerRule.fromMap(rows.first);
            if (input.expectedHash == null || input.expectedHash!.isEmpty) {
              throw const AuthoringFailure('PRECONDITION_REQUIRED',
                  '更新需 targetRuleId 和 expectedContentHash');
            }
            final actual = RuleContent.hash(RuleEditable.project(existing));
            if (actual != input.expectedHash) {
              throw AuthoringFailure('CONTENT_CONFLICT', '规则已被修改，请重新 get_rule',
                  {'actualContentHash': actual, 'targetRuleId': existing.id});
            }
            if (existing.id != input.rule.id ||
                existing.isDeepApp != input.rule.isDeepApp ||
                (existing.isDeepApp && existing.url != input.rule.url)) {
              throw const AuthoringFailure('IDENTITY_CHANGE', '更新不能改变规则身份');
            }
          }
          final conflicts = await tx.query('hk_rules',
              columns: ['id', 'title', 'url'],
              where:
                  '(id = ? OR title = ?${input.packageJson != null ? ' OR url = ?' : ''}) AND id != ?',
              whereArgs: [
                input.rule.id,
                input.rule.title,
                if (input.packageJson != null) input.rule.url,
                input.targetId ?? ''
              ]);
          if (conflicts.isNotEmpty) {
            throw AuthoringFailure(
                input.intent == 'auto'
                    ? 'PRECONDITION_REQUIRED'
                    : 'NEW_RULE_CONFLICT',
                '规则身份已存在，请读取后使用安全更新',
                {'candidates': conflicts});
          }
          final columns = (await tx.rawQuery('PRAGMA table_info(hk_rules)'))
              .map((r) => r['name'].toString())
              .toSet();
          final clean = RuleBatchUpsertHelper.buildCleanRowMap(
              input.rule, columns, now().millisecondsSinceEpoch);
          if (input.targetId != null) {
            clean.remove('create_time');
            await tx.update('hk_rules', clean,
                where: 'id = ?', whereArgs: [input.targetId]);
          } else {
            await tx.insert('hk_rules', clean,
                conflictAlgorithm: ConflictAlgorithm.abort);
          }
          await afterRuleWrite?.call(tx);
          if (input.packageJson != null) {
            final current = await tx.query('hk_storage',
                where: 'storage_key = ?', whereArgs: [packagesKey], limit: 1);
            final raw = current.isEmpty
                ? null
                : current.first['storage_value']?.toString();
            final list = raw == null || raw.isEmpty
                ? <dynamic>[]
                : List<dynamic>.from(jsonDecode(raw) as List);
            final appId = (input.packageJson!['app'] as Map)['id'];
            list.removeWhere(
                (v) => v is Map && v['app'] is Map && v['app']['id'] == appId);
            list.insert(0, input.packageJson);
            final ts = now().millisecondsSinceEpoch;
            final storageCols = (await tx.rawQuery('PRAGMA table_info(hk_storage)'))
                .map((r) => r['name']?.toString())
                .whereType<String>()
                .toSet();
            await tx.insert(
                'hk_storage',
                {
                  'storage_key': packagesKey,
                  'storage_value': jsonEncode(list),
                  'update_time': ts,
                  if (storageCols.contains('updated_at')) 'updated_at': ts,
                },
                conflictAlgorithm: ConflictAlgorithm.replace);
            VariableDao.invalidateReadCache(packagesKey);
          }
          await SyncTombstoneHelper.clearTombstonesForRule(
              tx, input.rule.id, input.rule.title);
          await tx.insert(table, {
            'commit_key': input.key,
            'signature': input.signature,
            'receipt': jsonEncode(input.receipt),
            'created_at': now().millisecondsSinceEpoch
          });
          await tx.rawDelete(
              'DELETE FROM $table WHERE commit_key IN (SELECT commit_key FROM $table ORDER BY created_at DESC, rowid DESC LIMIT -1 OFFSET 256)');
          return CommitOutcome(input.receipt, true);
        });
      });
  @override
  Future<Map<String, dynamic>> lookup(String key) => withDb((db) async {
        await _ensure(db);
        final rows = await db.query(table,
            where: 'commit_key = ?', whereArgs: [key], limit: 1);
        if (rows.isEmpty) {
          return {'state': 'not_found_or_expired', 'committed': null};
        }
        if (_expired(rows.first)) {
          return {'state': 'expired', 'committed': null};
        }
        return {
          'state': 'committed',
          'inputSignature': rows.first['signature'],
          'receipt': jsonDecode(rows.first['receipt'] as String)
        };
      });
  @override
  Future<HikerRule?> read(String id) => withDb((db) async {
        final rows = await db.query('hk_rules',
            where: 'id = ?', whereArgs: [id], limit: 1);
        return rows.isEmpty ? null : HikerRule.fromMap(rows.first);
      });
  @override
  Future<void> updateReceipt(String key, Map<String, dynamic> receipt) =>
      withDb((db) async {
        await db.update(table, {'receipt': jsonEncode(receipt)},
            where: 'commit_key = ?', whereArgs: [key]);
      });
  @override
  Future<void> refresh(HikerRule rule, Map<String, dynamic>? packageJson) =>
      onRefresh(rule, packageJson);
}
