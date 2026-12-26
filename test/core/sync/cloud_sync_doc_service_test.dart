import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/sync/cloud_sync_doc_models.dart';
import 'package:deepcloud_mobile/core/sync/cloud_sync_doc_service.dart';
import 'package:deepcloud_mobile/core/sync/sync_shortcut_classifier.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

Response<dynamic> _resp(int status, dynamic body, String path) => Response<dynamic>(
      requestOptions: RequestOptions(path: path),
      statusCode: status,
      data: body,
    );

void main() {
  test('GET 304 with unchanged local digest performs zero PUT calls and preserves remote', () async {
    final kv = <String, String>{};
    await E2eeSyncKeyService.instance.enableWithNewPassphrase(
      '7', passphrase: 'TestHistoryKey!7', iterations: 1000, kvWriteOverride: (k, v) async => kv[k] = v,
    );
    final calls = <String>[];
    final seenHeaders = <Map<String, String>?>[];
    const entries = [
      SyncShortcutEntry(
        key: 'k1',
        title: 'Rule 1',
        contentHash: 'h1',
        syncedHash: 'h1',
        originKind: 'dccloud',
        originCode: 'dccloud://1',
        state: RuleSyncState.syncedRef,
        updatedAt: 200,
      ),
    ];
    const history = [
      {'ruleTitle': 'R', 'detailUrl': 'https://a', 'title': 'A', 'updatedAt': 10},
    ];

    // First sync populates meta + cache
    final first = await CloudSyncDocService.instance.syncShortcutsAndHistory(
      userIdOverride: '7',
      loggedInOverride: true,
      kvReadOverride: (k) async => kv[k],
      kvWriteOverride: (k, v) async => kv[k] = v,
      localEntriesOverride: entries,
      localHistory: history,
      requestOverride: (method, path, {data, headers}) async {
        if (method == 'GET') {
          return _resp(200, {'code': '200', 'data': {'exists': false, 'version': 0, 'contentHash': '', 'gzipBytes': 0}}, path);
        }
        return _resp(
          200,
          {
            'code': '200',
            'data': {
              'version': 1,
              'contentHash': path.endsWith('rule_shortcuts_v1') ? 'hash_s1' : 'hash_h1',
              'gzipBytes': 50,
            }
          },
          path,
        );
      },
    );
    expect(first.ok, isTrue);

    // Second sync with identical local state: server returns 304 -> ZERO PUT calls!
    final second = await CloudSyncDocService.instance.syncShortcutsAndHistory(
      userIdOverride: '7',
      loggedInOverride: true,
      kvReadOverride: (k) async => kv[k],
      kvWriteOverride: (k, v) async => kv[k] = v,
      localEntriesOverride: entries,
      localHistory: history,
      requestOverride: (method, path, {data, headers}) async {
        calls.add('$method $path');
        seenHeaders.add(headers);
        if (method == 'GET') return _resp(304, null, path);
        fail('Should never PUT when GET returns 304 and local digest is unchanged: $method $path');
      },
    );
    expect(second.ok, isTrue);
    expect(second.notModified, isTrue);
    expect(calls.where((c) => c.startsWith('PUT')).isEmpty, isTrue);
    expect(seenHeaders.every((h) => h?['If-None-Match'] != null), isTrue);
  });

  test('GET 304 with changed local history merges against cached remote instead of wiping cloud', () async {
    final kv = <String, String>{};
    // Enable E2EE key for encrypted history test (low iteration count for test speed)
    await E2eeSyncKeyService.instance.enableWithNewPassphrase(
      '9',
      passphrase: 'TestHistoryKey!1',
      iterations: 1000,
      kvWriteOverride: (k, v) async => kv[k] = v,
    );
    final localKey9 = (await E2eeSyncKeyService.instance.loadLocalKey('9', kvReadOverride: (k) async => kv[k]))!;
    kv['cloud_sync_doc_meta_9_recent_history_v1'] = jsonEncode({
      'version': 2,
      'hash': 'h_old',
      'gzipBytes': 80,
      'localDigest': 'different_old_digest',
    });
    kv['cloud_sync_doc_cache_9_recent_history_v1'] = jsonEncode(E2eeSyncKeyService.encryptJson(
      {
        'schemaVersion': 1,
        'items': [
          {'id': 'R::https://remote', 'ruleTitle': 'R', 'detailUrl': 'https://remote', 'title': 'RemoteShow', 'updatedAt': 100},
        ],
      },
      key: localKey9.key,
      salt: localKey9.salt,
      iterations: localKey9.iterations,
    ));
    Map<String, dynamic>? uploadedHistoryPayload;

    final outcome = await CloudSyncDocService.instance.syncShortcutsAndHistory(
      userIdOverride: '9',
      loggedInOverride: true,
      kvReadOverride: (k) async => kv[k],
      kvWriteOverride: (k, v) async => kv[k] = v,
      localEntriesOverride: const [],
      localHistory: const [
        {'ruleTitle': 'R', 'detailUrl': 'https://local', 'title': 'LocalShow', 'updatedAt': 200},
      ],
      requestOverride: (method, path, {data, headers}) async {
        if (path.endsWith('rule_shortcuts_v1')) {
          if (method == 'GET') return _resp(200, {'code': '200', 'data': {'exists': false, 'version': 0, 'contentHash': ''}}, path);
          return _resp(200, {'code': '200', 'data': {'version': 1, 'contentHash': 's1', 'gzipBytes': 20}}, path);
        }
        if (method == 'GET') return _resp(304, null, path);
        uploadedHistoryPayload = (data as Map)['payload'] as Map<String, dynamic>;
        return _resp(200, {'code': '200', 'data': {'version': 3, 'contentHash': 'h_new', 'gzipBytes': 90}}, path);
      },
    );

    expect(outcome.ok, isTrue);
    expect(E2eeSyncKeyService.isEncryptedEnvelope(uploadedHistoryPayload), isTrue);
    expect(uploadedHistoryPayload.toString().contains('LocalShow'), isFalse);
    final decrypted = E2eeSyncKeyService.decryptEnvelope(uploadedHistoryPayload!, key: localKey9.key);
    final items = (decrypted['items'] as List).cast<Map>();
    expect(items.any((e) => e['title'] == 'RemoteShow'), isTrue);
    expect(items.any((e) => e['title'] == 'LocalShow'), isTrue);
  });

  test('handles 409 CAS merge-once retry and marks evictedKeys', () async {
    final kv = <String, String>{};
    var putAttempts = 0;

    final outcome = await CloudSyncDocService.instance.syncShortcutsAndHistory(
      userIdOverride: '42',
      loggedInOverride: true,
      kvReadOverride: (k) async => kv[k],
      kvWriteOverride: (k, v) async => kv[k] = v,
      localEntriesOverride: const [
        SyncShortcutEntry(
          key: 'local_1', title: 'Local', contentHash: 'h1', syncedHash: 'h1',
          originKind: 'dccloud', originCode: 'dccloud://1', state: RuleSyncState.syncedRef, updatedAt: 200,
        ),
        SyncShortcutEntry(
          key: 'old_evicted', title: 'Old', contentHash: 'h2', syncedHash: 'h2',
          originKind: 'market', originCode: 'mkt:2', state: RuleSyncState.syncedRef, updatedAt: 100,
        ),
      ],
      localHistory: const [],
      requestOverride: (method, path, {data, headers}) async {
        if (path.endsWith('rule_shortcuts_v1')) {
          if (method == 'GET') {
            return _resp(
              200,
              {
                'code': '200',
                'data': {
                  'docKey': 'rule_shortcuts_v1',
                  'exists': true,
                  'version': 1,
                  'contentHash': 'srv1',
                  'gzipBytes': 120,
                  'payload': {
                    'items': [
                      {
                        'key': 'remote_1', 'title': 'Remote', 'originKind': 'dccloud',
                        'originCode': 'dccloud://r', 'contentHash': 'hr', 'state': 'SYNCED_REF', 'updatedAt': 300,
                      }
                    ],
                  },
                },
              },
              path,
            );
          }
          putAttempts++;
          if (putAttempts == 1) {
            return _resp(409, {'code': '409', 'data': {'version': 2, 'contentHash': 'srv2'}}, path);
          }
          return _resp(
            200,
            {
              'code': '200',
              'data': {
                'docKey': 'rule_shortcuts_v1', 'version': 3, 'contentHash': 'srv3',
                'gzipBytes': 140, 'evictedKeys': ['old_evicted'],
              },
            },
            path,
          );
        }
        if (method == 'GET') return _resp(200, {'code': '200', 'data': {'exists': false, 'version': 0, 'contentHash': ''}}, path);
        return _resp(200, {'code': '200', 'data': {'version': 1, 'contentHash': 'hh', 'gzipBytes': 20}}, path);
      },
    );

    expect(outcome.ok, isTrue);
    expect(putAttempts, 2);
    expect(outcome.evictedKeys, ['old_evicted']);
    final savedIndex = jsonDecode(kv['cloud_sync_doc_index_42']!) as List;
    expect(savedIndex.cast<Map>().firstWhere((e) => e['key'] == 'old_evicted')['state'], 'EVICTED');
    expect(savedIndex.any((e) => e['key'] == 'remote_1'), isTrue);
  });

  test('markRuleUsed updates lastUsedAt for LRU protection', () async {
    final kv = <String, String>{
      'cloud_sync_doc_index_5': jsonEncode([
        const SyncShortcutEntry(
          key: 'r1', title: 'R1', contentHash: 'h1', state: RuleSyncState.syncedRef,
          originKind: 'dccloud', originCode: 'dccloud://1', lastUsedAt: 100, updatedAt: 100,
        ).toLocalJson(),
      ]),
    };
    await CloudSyncDocService.instance.markRuleUsed(
      'r1',
      userIdOverride: '5',
      kvReadOverride: (k) async => kv[k],
      kvWriteOverride: (k, v) async => kv[k] = v,
      nowMsOverride: 99999,
    );
    final updated = jsonDecode(kv['cloud_sync_doc_index_5']!) as List;
    expect((updated.single as Map)['lastUsedAt'], 99999);
  });

  test('markOversizedWebDavBackedUp flips only OVERSIZED entries', () async {
    final kv = <String, String>{
      'cloud_sync_doc_index_8': jsonEncode([
        const SyncShortcutEntry(
          key: 'big1', title: 'Big', contentHash: 'hb', state: RuleSyncState.oversized,
          reason: RuleSyncReason.sizeLimit, webdavBackedUp: false, updatedAt: 100,
        ).toLocalJson(),
        const SyncShortcutEntry(
          key: 'ref1', title: 'Ref', contentHash: 'hr', state: RuleSyncState.syncedRef,
          originKind: 'dccloud', originCode: 'dccloud://1', webdavBackedUp: false, updatedAt: 100,
        ).toLocalJson(),
      ]),
    };
    final count = await CloudSyncDocService.instance.markOversizedWebDavBackedUp(
      userIdOverride: '8',
      kvReadOverride: (k) async => kv[k],
      kvWriteOverride: (k, v) async => kv[k] = v,
    );
    expect(count, 1);
    final updated = (jsonDecode(kv['cloud_sync_doc_index_8']!) as List).cast<Map>();
    expect(updated.firstWhere((e) => e['key'] == 'big1')['webdavBackedUp'], isTrue);
    expect(updated.firstWhere((e) => e['key'] == 'ref1')['webdavBackedUp'], isFalse);
  });

  test('CloudSyncIndexHelper rebuilds index, tombstones removed synced rules, and derives opaque protectedKeys', () async {
    final existing = [
      const SyncShortcutEntry(
        key: 'keep_1', title: 'Alpha', contentHash: 'ha', syncedHash: 'ha',
        originKind: 'dccloud', originCode: 'dccloud://alpha', state: RuleSyncState.syncedRef, updatedAt: 100,
      ),
      const SyncShortcutEntry(
        key: 'gone_1', title: 'Removed', contentHash: 'hg', syncedHash: 'hg',
        originKind: 'dccloud', originCode: 'dccloud://gone', state: RuleSyncState.syncedRef, updatedAt: 100,
      ),
    ];
    final localRules = [
      HikerRule(id: 'keep_1', title: 'Alpha', url: 'https://a.example', findRule: 'js:setResult([]);'),
      HikerRule(id: 'new_local', title: 'LocalNew', url: 'https://b.example', findRule: 'js:setResult([]);'),
    ];
    final rebuilt = await CloudSyncIndexHelper.rebuildFromLocalRules(
      uid: 'u1',
      existing: existing,
      rulesOverride: localRules,
      nowMsOverride: 500,
    );
    expect(rebuilt.firstWhere((e) => e.key == 'keep_1').state, RuleSyncState.syncedRef);
    expect(rebuilt.firstWhere((e) => e.key == 'gone_1').state, RuleSyncState.deleted);
    expect(rebuilt.firstWhere((e) => e.key == 'new_local').state, RuleSyncState.localOnly);

    final protectedKeys = CloudSyncIndexHelper.computeProtectedKeys(
      entries: rebuilt,
      localHistory: const [
        {'ruleTitle': 'Alpha', 'detailUrl': 'https://a.example/1'},
        {'ruleTitle': 'Unknown', 'detailUrl': 'https://x.example/2'},
      ],
    );
    expect(protectedKeys, ['keep_1']);
  });

  test('detectOriginFromInput, recordRuleOrigin, and empty-doc zero-PUT short-circuit', () async {
    expect(CloudSyncIndexHelper.detectOriginFromInput('dccloud://ABCD12')?.kind, 'dccloud');
    expect(CloudSyncIndexHelper.detectOriginFromInput('https://repo.example/r.json')?.kind, 'sub_url');
    expect(CloudSyncIndexHelper.detectOriginFromInput('https://repo.example/r.json?token=xyz'), isNull);
    expect(CloudSyncIndexHelper.detectOriginFromInput('{"title":"raw"}\n{"title":"2"}'), isNull);

    final kv = <String, String>{};
    await CloudSyncDocService.instance.recordRuleOrigin(
      HikerRule(id: 'dc_1', title: 'CloudRule', url: 'https://a.example', findRule: 'js:;'),
      originKind: 'dccloud',
      originCode: 'dccloud://ABCD12',
      userIdOverride: 'u_origin',
      kvReadOverride: (k) async => kv[k],
      kvWriteOverride: (k, v) async => kv[k] = v,
      nowMsOverride: 100,
    );
    final saved = CloudSyncIndexHelper.decodeIndex(kv['cloud_sync_doc_index_u_origin']);
    expect(saved.single.state, RuleSyncState.syncedRef);
    expect(saved.single.originCode, 'dccloud://ABCD12');

    // Empty remote + empty local cloud shortcuts -> ZERO PUT
    final emptyKv = <String, String>{};
    final out = await CloudSyncDocService.instance.syncShortcutsAndHistory(
      userIdOverride: 'u_empty',
      loggedInOverride: true,
      kvReadOverride: (k) async => emptyKv[k],
      kvWriteOverride: (k, v) async => emptyKv[k] = v,
      localEntriesOverride: const [],
      e2eeEnabledOverride: false,
      requestOverride: (method, path, {data, headers}) async {
        if (method == 'GET') {
          return _resp(200, {'code': '200', 'data': {'exists': false, 'version': 0, 'contentHash': ''}}, path);
        }
        fail('Must not PUT empty rule_shortcuts_v1 when remote does not exist');
      },
    );
    expect(out.ok, isTrue);
    expect(out.notModified, isTrue);
  });

  test('CloudShortcutRecoveryService recovers missing rule once and marks 404 expired', () async {
    final kv = <String, String>{
      'cloud_sync_doc_index_u_rec': jsonEncode([
        const SyncShortcutEntry(
          key: 'r_ok', title: 'OkRule', contentHash: 'h1', syncedHash: 'h1',
          originKind: 'dccloud', originCode: 'dccloud://OK1', state: RuleSyncState.syncedRef, updatedAt: 100,
        ).toLocalJson(),
        const SyncShortcutEntry(
          key: 'r_404', title: 'DeadRule', contentHash: 'h2', syncedHash: 'h2',
          originKind: 'dccloud', originCode: 'dccloud://DEAD', state: RuleSyncState.syncedRef, updatedAt: 100,
        ).toLocalJson(),
        const SyncShortcutEntry(
          key: 'r_local', title: 'AlreadyHere', contentHash: 'h3', syncedHash: 'h3',
          originKind: 'dccloud', originCode: 'dccloud://HERE', state: RuleSyncState.syncedRef, updatedAt: 100,
        ).toLocalJson(),
      ]),
    };

    final res = await CloudShortcutRecoveryService.instance.recoverMissingRules(
      userIdOverride: 'u_rec',
      kvReadOverride: (k) async => kv[k],
      kvWriteOverride: (k, v) async => kv[k] = v,
      localIdsOverride: const {'r_local'},
      localTitlesOverride: const {'AlreadyHere'},
      importerOverride: (entry) async {
        if (entry.key == 'r_ok') return (success: true, message: 'ok');
        return (success: false, message: 'HTTP 404 资源不存在');
      },
    );
    expect(res.recovered, 1);
    expect(res.expired, 1);
    expect(res.failed, 0);

    final after = CloudSyncIndexHelper.decodeIndex(kv['cloud_sync_doc_index_u_rec']);
    expect(after.firstWhere((e) => e.key == 'r_ok').recoveredOnce, isTrue);
    expect(after.firstWhere((e) => e.key == 'r_404').state, RuleSyncState.expiredNeedsFix);
    expect(after.firstWhere((e) => e.key == 'r_404').reason, RuleSyncReason.remote404);

    // Second pass skips both recoveredOnce and expiredNeedsFix
    final second = await CloudShortcutRecoveryService.instance.findPendingRecoverable(
      userIdOverride: 'u_rec',
      kvReadOverride: (k) async => kv[k],
      localIdsOverride: const {'r_local'},
      localTitlesOverride: const {'AlreadyHere'},
    );
    expect(second, isEmpty);
  });

  test('String-encoded version and gzipBytes from backend do not trigger num? cast error', () async {
    final kv = <String, String>{};
    await E2eeSyncKeyService.instance.enableWithNewPassphrase(
      '12',
      passphrase: 'TestStringNum!12',
      iterations: 1000,
      kvWriteOverride: (k, v) async => kv[k] = v,
    );
    const entries = [
      SyncShortcutEntry(
        key: 's1',
        title: 'Rule S1',
        contentHash: 'hs1',
        syncedHash: 'hs1',
        originKind: 'dccloud',
        originCode: 'dccloud://S1',
        state: RuleSyncState.syncedRef,
        updatedAt: 200,
      ),
    ];
    final outcome = await CloudSyncDocService.instance.syncShortcutsAndHistory(
      userIdOverride: '12',
      loggedInOverride: true,
      kvReadOverride: (k) async => kv[k],
      kvWriteOverride: (k, v) async => kv[k] = v,
      localEntriesOverride: entries,
      localHistory: const [
        {'ruleTitle': 'R', 'detailUrl': 'https://a', 'title': 'A', 'updatedAt': 10},
      ],
      requestOverride: (method, path, {data, headers}) async {
        if (method == 'GET') {
          return _resp(
            200,
            {
              'code': '200',
              'data': {'exists': true, 'version': '3', 'contentHash': 'h3', 'gzipBytes': '64'},
            },
            path,
          );
        }
        return _resp(
          200,
          {
            'code': '200',
            'data': {'version': '4', 'contentHash': 'h4', 'gzipBytes': '72'},
          },
          path,
        );
      },
    );
    expect(outcome.ok, isTrue);
    final meta = CloudSyncDocCodec.parseMeta(kv['cloud_sync_doc_meta_12_rule_shortcuts_v1']);
    expect(meta.version, 4);
    expect(meta.gzipBytes, 72);
  });
}
