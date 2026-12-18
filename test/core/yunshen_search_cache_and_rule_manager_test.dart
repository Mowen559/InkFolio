import 'dart:convert';
import 'dart:io';

import 'package:deepcloud_mobile/core/dsl/dsl_capability_policy.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_hiker_interop_helper.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:flutter_test/flutter_test.dart';

String _yunshenRulePath() {
  const candidates = [
    '../deepcloud-rules/rules/video/rule-yunshen/rule.json',
    'D:/deepcloud/deepcloud/deepcloud-rules/rules/video/rule-yunshen/rule.json',
  ];
  for (final p in candidates) {
    if (File(p).existsSync()) return p;
  }
  throw StateError('无法定位 rule-yunshen/rule.json');
}

void main() {
  test('DslIsolateExecutor 对未声明 cacheTtlMs 的 callHikerRule 不走 90s 隐式缓存', () async {
    DslIsolateExecutor.evictAllForTest();
    var bridgeCalls = 0;
    final executor = DslIsolateExecutor(
      capabilityPolicy: DslCapabilityPolicy(
        prompt: (_, __, ___) async => true,
        read: (_) async => const [],
        write: (_, __) async {},
      ),
      legacyHikerBridge: (req) async {
        bridgeCalls++;
        return [
          {'title': 'call-$bridgeCalls', 'extra': {'name': '规则A'}},
        ];
      },
    );
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'app': {'id': 'test-uncached-hiker', 'name': 'Test', 'version': 1, 'entryPage': 'home'},
      'pipelines': {
        'listDynamic': {
          'steps': [
            {'op': 'callHikerRule', 'rule': 'self', 'stage': 'eval', 'script': 'js:setResult([])'},
          ],
        },
        'listCached': {
          'cacheTtlMs': 60000,
          'steps': [
            {'op': 'callHikerRule', 'rule': 'self', 'stage': 'eval', 'script': 'js:setResult([])'},
          ],
        },
      },
      'pages': {
        'home': {'title': 'H', 'root': {'id': 'r', 'type': 'Page'}},
      },
    });

    final r1 = await executor.execute(pkg, 'listDynamic', {});
    final r2 = await executor.execute(pkg, 'listDynamic', {});
    expect(r1.fromCache, isFalse);
    expect(r2.fromCache, isFalse);
    expect(bridgeCalls, 2);

    final c1 = await executor.execute(pkg, 'listCached', {});
    final c2 = await executor.execute(pkg, 'listCached', {});
    expect(c1.fromCache, isFalse);
    expect(c2.fromCache, isTrue);
    expect(bridgeCalls, 3);
  });

  test('DslHikerInteropHelper 透传 extra.name 至顶层 name', () {
    final rule = HikerRule(id: 'rule-yunshen', title: '云深', url: 'hiker://empty', type: 'deep_app');
    final items = [
      RuleItem(
        title: '✅ 必应',
        desc: '已启用说明',
        colType: ArticleColType.text1,
        url: 'https://cn.bing.com/',
        extra: const {'name': '必应', 'badge': '已启用'},
      ),
    ];
    final normalized = DslHikerInteropHelper.normalizeRuleItems(items, rule);
    expect(normalized.length, 1);
    expect(normalized.first['name'], '必应');
    expect(normalized.first['subtitle'], '已启用说明');
    expect(normalized.first['badge'], '已启用');
    expect((normalized.first['extra'] as Map)['name'], '必应');
  });

  test('rule-yunshen 规则管理绑定 extra.name、置顶优先排序与搜索缓存脚本逻辑完备', () {
    final jsonMap = jsonDecode(File(_yunshenRulePath()).readAsStringSync()) as Map<String, dynamic>;
    final pipelines = jsonMap['pipelines'] as Map<String, dynamic>;
    final pages = jsonMap['pages'] as Map<String, dynamic>;

    final searchScript = (pipelines['search']['steps'] as List)
        .firstWhere((s) => s['op'] == 'callHikerRule')['script'] as String;
    expect(searchScript, contains('loydgik_sc_v1_'));
    expect(searchScript, contains('loydgik_rules_rev'));
    expect(searchScript, contains('if (useful[p].pinned) ordered.push(useful[p])'));

    final manageScript = (pipelines['manageCustomRule']['steps'] as List).first['script'] as String;
    expect(manageScript, contains('item.pinned = true'));
    expect(manageScript, contains("setItem('loydgik_rules_rev'"));

    final ruleMgr = pages['ruleManager'] as Map<String, dynamic>;
    final ruleMgrJson = jsonEncode(ruleMgr);
    expect(ruleMgrJson, contains(r'${item.extra.name || item.name || item.title}'));
    expect(ruleMgrJson, contains('"bypassCache":true'));
    expect(ruleMgrJson, contains('全部启用'));
    expect(ruleMgrJson, contains('全部禁用'));

    final sou = pages['sou'] as Map<String, dynamic>;
    final souJson = jsonEncode(sou);
    expect(souJson, contains('继续搜索更多源'));
    expect(souJson, contains('"forceSearch":"1"'));
  });
}
