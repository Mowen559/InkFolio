import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/rule_authoring_dao.dart';
import 'package:deepcloud_mobile/core/rules/authoring/rule_safe_save.dart';
import 'package:deepcloud_mobile/core/rules/authoring/rule_content.dart';
import 'package:deepcloud_mobile/core/rules/authoring/rule_editable.dart';
import 'package:deepcloud_mobile/core/rules/authoring/authoring_run_store.dart';
import 'package:deepcloud_mobile/core/rules/deep_app_rule_generator.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  late Database db;
  late RuleAuthoringDao dao;
  late RuleSafeSave service;
  late AuthoringRunStore runs;
  var refreshes = 0,
      failWrite = false,
      failRefresh = false,
      failRead = false,
      failReadAfterRefresh = false;
  var now = DateTime(2026, 12, 8);
  Map<String, dynamic> rule([String title = '中立规则']) => {
        'title': title,
        'url': 'https://example.invalid/',
        'version': 1,
        'find_rule': 'js: setResult([]);',
        'custom': {'retained': '元数据\r\n'}
      };
  setUp(() async {
    sqfliteFfiInit();
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    final row = HikerRule(id: 'r', title: 'x', url: 'hiker://empty').toMap();
    final columns = row.keys
        .where((k) => !['create_time', 'updated_at', 'is_deleted'].contains(k))
        .map((k) => '"$k" TEXT${k == 'id' ? ' PRIMARY KEY' : ''}')
        .join(',');
    await db.execute(
        'CREATE TABLE hk_rules ($columns, create_time INTEGER, updated_at INTEGER,is_deleted INTEGER)');
    await db.execute(
        'CREATE TABLE hk_storage (storage_key TEXT PRIMARY KEY,storage_value TEXT,update_time INTEGER)');
    await db.execute(
        'CREATE TABLE hk_sync_tombstones (table_name TEXT,entity_id TEXT,entity_title TEXT)');
    refreshes = 0;
    failWrite = false;
    failRefresh = false;
    failRead = false;
    now = DateTime(2026, 12, 8);
    Future<T> withDb<T>(Future<T> Function(Database) action) async {
      if (failRead) throw StateError('readback unavailable');
      return action(db);
    }

    dao = RuleAuthoringDao(
        withDb: withDb,
        clock: () => now,
        onRefresh: (r, p) async {
          refreshes++;
          if (failReadAfterRefresh) failRead = true;
          if (failRead) return;
          if (failRefresh) throw StateError('refresh failed');
        },
        afterRuleWrite: (tx) async {
          if (failWrite) throw StateError('second write failed');
        });
    runs = AuthoringRunStore();
    service = RuleSafeSave(dao, runs);
  });
  tearDown(() async {
    await db.close();
  });
  test('A25/A29 离线保存、双哈希、回读和元数据保留', () async {
    final input = rule();
    final r = await service.save({
      'intent': 'create',
      'rule': input,
      'group': '作者分组',
      'idempotencyKey': 'create'
    });
    expect(r['saved'], true);
    expect(r['readback'], 'passed');
    expect(r['inputContentHash'], RuleContent.hash(input));
    expect(r['committedContentHash'], isNot(r['inputContentHash']));
    expect(r['normalizationChanges'], contains('/id'));
    expect(r['committedVerification']['status'], 'not_run');
    expect(r['stages']['execution']['status'], 'not_run');
    final stored = await dao.read(r['id']);
    expect(RuleEditable.project(stored!)['custom'], input['custom']);
    expect(stored.group, '作者分组');
    expect(RuleContent.hash(RuleEditable.project(stored)),
        r['committedContentHash']);
  });
  test('A18 同一基线的两个作者仅一位成功', () async {
    final first =
        await service.save({'rule': rule(), 'idempotencyKey': 'initial'});
    final baseline = Map<String, dynamic>.from(first['normalizedRule'] as Map);
    Future<dynamic> update(String who) => service.save({
          'intent': 'update',
          'rule': {...baseline, 'author': who},
          'targetRuleId': first['id'],
          'expectedContentHash': first['contentHash'],
          'idempotencyKey': who
        });
    final a = update('a').then<dynamic>((v) => v, onError: (Object e) => e);
    final b = update('b').then<dynamic>((v) => v, onError: (Object e) => e);
    final results = await Future.wait([a, b]);
    expect(results.whereType<Map>().length, 1);
    expect(
        results.whereType<AuthoringFailure>().single.code, 'CONTENT_CONFLICT');
    expect((await db.query('hk_rules')).length, 1);
  });
  test('A19 保存同一请求三次只有一次提交和通知', () async {
    final args = {'intent': 'create', 'rule': rule(), 'idempotencyKey': 'same'};
    final a = await service.save(args),
        b = await service.save(args),
        c = await service.save(args);
    expect(a, b);
    expect(b, c);
    expect(refreshes, 1);
    expect((await db.query(RuleAuthoringDao.table)).length, 1);
  });
  test('A20 同幂等键不同内容必须冲突', () async {
    await service.save({'rule': rule(), 'idempotencyKey': 'same'});
    await expectLater(
        service.save({'rule': rule('别的规则'), 'idempotencyKey': 'same'}),
        throwsA(isA<AuthoringFailure>()
            .having((e) => e.code, 'code', 'IDEMPOTENCY_CONFLICT')));
  });
  test('旧式标题覆盖、显式新建同名和目标丢失均拒绝', () async {
    await service.save({'rule': rule(), 'idempotencyKey': 'initial'});
    await expectLater(
        service.save({'rule': rule(), 'idempotencyKey': 'old-client'}),
        throwsA(isA<AuthoringFailure>()
            .having((e) => e.code, 'code', 'PRECONDITION_REQUIRED')));
    await expectLater(
        service.save(
            {'intent': 'create', 'rule': rule(), 'idempotencyKey': 'new'}),
        throwsA(isA<AuthoringFailure>()
            .having((e) => e.code, 'code', 'NEW_RULE_CONFLICT')));
    await expectLater(
        service.save({
          'intent': 'update',
          'rule': rule(),
          'targetRuleId': 'gone',
          'expectedContentHash': 'x'
        }),
        throwsA(isA<AuthoringFailure>()
            .having((e) => e.code, 'code', 'TARGET_NOT_FOUND')));
  });
  test('A21 DeepApp 中途失败全回滚，不发通知', () async {
    final raw = Map<String, dynamic>.from(
        DeepAppRuleGenerator.generate(mode: 'blank')['rule'] as Map);
    failWrite = true;
    await expectLater(service.save({'rule': raw, 'idempotencyKey': 'fail'}),
        throwsStateError);
    expect(await db.query('hk_rules'), isEmpty);
    expect(await db.query('hk_storage'), isEmpty);
    expect(await db.query(RuleAuthoringDao.table), isEmpty);
    expect(refreshes, 0);
  });
  test('两个 DeepApp 并发提交到共享包变量不丢项', () async {
    Map<String, dynamic> app(String id) {
      final raw = Map<String, dynamic>.from(
          DeepAppRuleGenerator.generate(mode: 'blank', title: id)['rule']
              as Map);
      raw['app'] = {...raw['app'] as Map, 'id': id};
      return raw;
    }

    await Future.wait([
      service.save({'rule': app('one'), 'idempotencyKey': 'one'}),
      service.save({'rule': app('two'), 'idempotencyKey': 'two'})
    ]);
    final vars = await db.query('hk_storage',
        where: 'storage_key = ?', whereArgs: [RuleAuthoringDao.packagesKey]);
    expect(
        (jsonDecode(vars.single['storage_value'] as String) as List).length, 2);
    expect((await db.query('hk_rules')).length, 2);
  });
  test('A22 提交成功但刷新失败单独报告', () async {
    failRefresh = true;
    final r = await service.save({'rule': rule(), 'idempotencyKey': 'refresh'});
    expect(r['committed'], true);
    expect(r['refresh'], 'blocked');
    expect(r['readback'], 'passed');
    expect((await db.query('hk_rules')).length, 1);
  });
  test('回执可跨 DAO 实例读取，过期明确标记', () async {
    await service.save({'rule': rule(), 'idempotencyKey': 'receipt'});
    final receipt =
        await service.save({'receiptOnly': true, 'idempotencyKey': 'receipt'});
    expect(receipt['state'], 'committed');
    final reopened = RuleAuthoringDao(
        withDb: <T>(action) => action(db),
        onRefresh: (r, p) async {},
        clock: () => now);
    expect((await reopened.lookup('receipt'))['receipt'], receipt['receipt']);
    now = now.add(const Duration(days: 2));
    expect((await dao.lookup('receipt'))['state'], 'expired');
    await expectLater(
        service.save({'rule': rule(), 'idempotencyKey': 'receipt'}),
        throwsA(isA<AuthoringFailure>()
            .having((e) => e.code, 'code', 'RECEIPT_EXPIRED')));
  });
  test('错误 runId 或其他版本的验证不能附作保存证据', () async {
    await expectLater(
        service.save(
            {'rule': rule(), 'idempotencyKey': 'evidence', 'runId': 'missing'}),
        throwsA(isA<AuthoringFailure>()
            .having((e) => e.code, 'code', 'EVIDENCE_MISMATCH')));
    expect(await db.query('hk_rules'), isEmpty);
  });
  test('A21 真正第二表 SQL 故障使规则、变量、回执全部回滚', () async {
    await db.execute(
        "CREATE TRIGGER reject_packages BEFORE INSERT ON hk_storage BEGIN SELECT RAISE(ABORT, 'injected storage failure'); END");
    final raw = Map<String, dynamic>.from(
        DeepAppRuleGenerator.generate(mode: 'blank')['rule'] as Map);
    await expectLater(
        service.save({'rule': raw, 'idempotencyKey': 'sql-failure'}),
        throwsA(isA<DatabaseException>()));
    expect(await db.query('hk_rules'), isEmpty);
    expect(await db.query('hk_storage'), isEmpty);
    expect(await db.query(RuleAuthoringDao.table), isEmpty);
    expect(refreshes, 0);
  });
  test('A22 同请求恢复刷新不再提交规则', () async {
    final args = {'rule': rule(), 'idempotencyKey': 'refresh-recovery'};
    failRefresh = true;
    final first = await service.save(args);
    expect(first['refresh'], 'blocked');
    failRefresh = false;
    final second = await service.save(args);
    expect(second['refresh'], 'passed');
    expect(second['commitId'], first['commitId']);
    expect((await db.query(RuleAuthoringDao.table)).length, 1);
    expect(refreshes, 2);
  });
  test('A15/A29 回读中断后恢复回读及幂等刷新，不再提交', () async {
    final args = {'rule': rule(), 'idempotencyKey': 'read-recovery'};
    failReadAfterRefresh = true;
    final first = await service.save(args);
    expect(first['committed'], true);
    expect(first['readback'], 'unknown');
    failRead = false;
    failReadAfterRefresh = false;
    final second = await service.save(args);
    expect(second['readback'], 'passed');
    expect(second['commitId'], first['commitId']);
    expect((await db.query('hk_rules')).length, 1);
    expect(refreshes, 2); // 状态未落盘时允许重复幂等刷新，规则提交仍只有一次。
  });
  test('A15 持久保存回执重放不依赖短期运行回执', () async {
    final raw = rule();
    final registration =
        runs.begin('verification', 'signature', RuleContent.hash(raw));
    registration.run.finish({
      'verification': {'status': 'passed'}
    });
    final args = {
      'rule': raw,
      'idempotencyKey': 'durable',
      'runId': registration.run.runId
    };
    final first = await service.save(args);
    service = RuleSafeSave(dao, AuthoringRunStore());
    final replay = await service.save(args);
    expect(replay['commitId'], first['commitId']);
    expect(refreshes, 1);
  });
  test('DeepApp 规则源码与包变量一致，完整回读后仍可执行和更新', () async {
    final raw = Map<String, dynamic>.from(
        DeepAppRuleGenerator.generate(mode: 'blank')['rule'] as Map);
    final saved =
        await service.save({'rule': raw, 'idempotencyKey': 'full-source'});
    final stored = await dao.read(saved['id']);
    expect(jsonDecode(stored!.sourceJson!), raw);
    expect(RuleEditable.project(stored)['app'], raw['app']);
    expect(saved['committedContentHash'],
        RuleContent.hash({...raw, 'group': '默认'}));
    final vars = await db.query('hk_storage');
    expect((jsonDecode(vars.single['storage_value'] as String) as List).single,
        raw);
  });
  test('strictWarnings 拒绝带警告草稿且无数据库写入', () async {
    await expectLater(
        service.save({
          'rule': {'title': '警告规则', 'url': 'hiker://empty', 'class_name': '分类'},
          'strictWarnings': true
        }),
        throwsA(isA<AuthoringFailure>()));
    expect(await db.query('hk_rules'), isEmpty);
  });
}
