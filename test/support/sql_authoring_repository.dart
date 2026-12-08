import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/rule_authoring_dao.dart';
import 'package:deepcloud_mobile/core/rules/authoring/rule_commit_repository.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

/// 既有端口测试也使用真实事务仓储，不把普通 save 回调冒充安全提交。
class TestSqlAuthoringRepository implements RuleCommitRepository {
  final List<HikerRule> Function() store;
  Future<RuleAuthoringDao>? _opened;
  TestSqlAuthoringRepository(this.store);
  Future<RuleAuthoringDao> get _dao => _opened ??= _open();
  Future<RuleAuthoringDao> _open() async {
    sqfliteFfiInit();
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    addTearDown(db.close);
    final keys = HikerRule(id: 'r', title: 'x', url: 'hiker://empty')
        .toMap()
        .keys
        .where((k) => !['create_time', 'updated_at', 'is_deleted'].contains(k));
    final columns = keys.map((k) => '"$k" TEXT${k == 'id' ? ' PRIMARY KEY' : ''}').join(',');
    await db.execute('CREATE TABLE hk_rules ($columns,create_time INTEGER,updated_at INTEGER,is_deleted INTEGER)');
    await db.execute('CREATE TABLE hk_storage (storage_key TEXT PRIMARY KEY,storage_value TEXT,update_time INTEGER)');
    for (final r in store()) {
      await db.insert('hk_rules', r.toMap());
    }
    Future<T> withDb<T>(Future<T> Function(Database) action) => action(db);
    return RuleAuthoringDao(
        withDb: withDb,
        onRefresh: (r, p) async {
          final rows = store();
          final index = rows.indexWhere((v) => v.id == r.id);
          if (index >= 0) {
            rows[index] = r;
          } else {
            rows.add(r);
          }
        });
  }

  @override
  Future<CommitOutcome> commit(RuleCommit input) async => (await _dao).commit(input);
  @override
  Future<Map<String, dynamic>> lookup(String key) async => (await _dao).lookup(key);
  @override
  Future<HikerRule?> read(String id) async => (await _dao).read(id);
  @override
  Future<void> updateReceipt(String key, Map<String, dynamic> receipt) async =>
      (await _dao).updateReceipt(key, receipt);
  @override
  Future<void> refresh(HikerRule rule, Map<String, dynamic>? pkg) async => (await _dao).refresh(rule, pkg);
}
