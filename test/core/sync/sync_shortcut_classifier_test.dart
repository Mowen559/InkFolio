import 'package:deepcloud_mobile/core/sync/sync_shortcut_classifier.dart';
import 'package:deepcloud_mobile/core/sync/sync_storage_filter.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('computeStaticRuleHash ignores runtime metadata and reacts to static edits', () {
    final a = HikerRule(
      id: 'r1',
      title: 'Demo',
      url: 'https://example.com',
      findRule: 'js:setResult([]);',
      version: '1',
    );
    final b = a.copyWith(icon: 'https://new-icon.example.com/1.png');
    expect(
      SyncShortcutClassifier.computeStaticRuleHash(a),
      SyncShortcutClassifier.computeStaticRuleHash(b),
    );
    final c = a.copyWith(findRule: 'js:setResult([{title:"changed"}]);');
    expect(
      SyncShortcutClassifier.computeStaticRuleHash(a),
      isNot(SyncShortcutClassifier.computeStaticRuleHash(c)),
    );
  });

  test('marks >64KB and local-dep rules as OVERSIZED and never converts them', () {
    final bigRule = HikerRule(
      id: 'big',
      title: 'Big Rule',
      url: 'https://example.com',
      findRule: 'a' * (70 * 1024),
    );
    final bigEntry = SyncShortcutClassifier.classifyRule(rule: bigRule, nowMs: 100);
    expect(bigEntry.state, RuleSyncState.oversized);
    expect(bigEntry.reason, RuleSyncReason.sizeLimit);

    final localDepRule = HikerRule(
      id: 'local_dep',
      title: 'Local Dep Rule',
      url: 'https://example.com',
      findRule: 'js: require("hiker://files/lib/core.js");',
    );
    final localDepEntry = SyncShortcutClassifier.classifyRule(
      rule: localDepRule,
      hasWebDav: true,
      nowMs: 100,
    );
    expect(localDepEntry.state, RuleSyncState.oversized);
    expect(localDepEntry.reason, RuleSyncReason.localDep);
  });

  test('reuses origin short-code, skips reconvert, and blocks EVICTED resurrection', () {
    final rule = HikerRule(
      id: 'r_ref',
      title: 'Ref Rule',
      url: 'https://example.com',
      findRule: 'js:setResult([]);',
    );
    final synced = SyncShortcutClassifier.classifyRule(
      rule: rule,
      originKind: 'dccloud',
      originCode: 'dccloud://AbCd12',
      nowMs: 100,
    );
    expect(synced.state, RuleSyncState.syncedRef);
    expect(synced.originCode, 'dccloud://AbCd12');

    // Subsequent classification with same hash preserves synced entry verbatim
    final reused = SyncShortcutClassifier.classifyRule(rule: rule, previous: synced, nowMs: 999);
    expect(reused.state, RuleSyncState.syncedRef);
    expect(reused.updatedAt, 100);

    // Evicted entry stays EVICTED until newer interaction + quota headroom
    final evicted = synced.copyWith(
      state: RuleSyncState.evicted,
      reason: RuleSyncReason.quota,
      evictedAt: 500,
      lastUsedAt: 400,
    );
    final stillEvicted = SyncShortcutClassifier.classifyRule(
      rule: rule,
      previous: evicted,
      hasQuotaHeadroom: true,
      nowMs: 1000,
    );
    expect(stillEvicted.state, RuleSyncState.evicted);

    // Unknown local rule never auto-converts to third-party paste
    final rawLocal = SyncShortcutClassifier.classifyRule(
      rule: HikerRule(id: 'r_raw', title: 'Raw', url: 'https://x.com', findRule: 'js:;'),
      nowMs: 100,
    );
    expect(rawLocal.state, RuleSyncState.localOnly);
    expect(rawLocal.reason, RuleSyncReason.noRef);
  });

  test('mergeRecentHistory deduplicates, strips data-URI picUrl, and caps at 200', () {
    final local = List.generate(
      150,
      (i) => {
        'ruleTitle': 'R',
        'detailUrl': 'https://ex.com/$i',
        'title': 'Item $i',
        'picUrl': i == 10 ? 'data:image/png;base64,AAA' : 'https://img.ex.com/$i.jpg',
        'updatedAt': 100 + i,
      },
    );
    final remote = List.generate(
      100,
      (i) => {
        'ruleTitle': 'R',
        'detailUrl': 'https://ex.com/${120 + i}',
        'title': 'Remote ${120 + i}',
        'updatedAt': 500 + i,
      },
    );
    final merged = SyncShortcutClassifier.mergeRecentHistory(local, remote);
    expect(merged.length, 200);
    expect(merged.first['title'], 'Remote 219');
    expect(merged.any((e) => '${e['picUrl'] ?? ''}'.startsWith('data:')), isFalse);
  });

  test('SyncStorageFilter blocks netdisk, vault, Trakt, handoff pointer, and @cookie keys', () {
    const blocked = [
      'dsl_netdisk_accounts_v1',
      'dsl_local_vault_v1',
      'dsl_local_vault_rules_v1',
      'trakt_session_v1',
      'trakt_outbox_v1',
      'last_active_playback_pointer',
      'agentPairingToken',
      'quark_cookie',
      'baiduCookie',
      'pan123_token',
      'pan.quark.cn@cookie',
      'cloud_sync_e2ee_key_1001',
    ];
    for (final k in blocked) {
      expect(SyncStorageFilter.isLocalOnlyStorageKey(k), isTrue, reason: 'Expected $k to be blocked');
    }
    expect(SyncStorageFilter.isLocalOnlyStorageKey('user_theme_custom_label'), isFalse);
  });

  test('blocks originCode URLs carrying sensitive query tokens from cloud shortcuts', () {
    final rule = HikerRule(
      id: 'sub_secret',
      title: 'Private Sub',
      url: 'https://example.com',
      findRule: 'js:setResult([]);',
    );
    final entry = SyncShortcutClassifier.classifyRule(
      rule: rule,
      originKind: 'sub_url',
      originCode: 'https://sub.example.com/rules.json?token=supersecret123',
      nowMs: 100,
    );
    expect(entry.state, RuleSyncState.localOnly);
    expect(entry.reason, RuleSyncReason.privateOnly);
    expect(entry.originCode, isEmpty);
  });
}
