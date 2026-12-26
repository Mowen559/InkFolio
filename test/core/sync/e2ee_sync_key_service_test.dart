import 'dart:typed_data';
import 'package:deepcloud_mobile/core/sync/cloud_sync_doc_service.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/cloud_e2ee_sync_card.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Response<dynamic> _resp(int status, dynamic body, String path) => Response<dynamic>(
      requestOptions: RequestOptions(path: path),
      statusCode: status,
      data: body,
    );

void main() {
  test('E2EE encrypts on device A, unlocks once on device B, and rejects wrong passphrase', () async {
    final kvA = <String, String>{};
    final kvB = <String, String>{};
    final svc = E2eeSyncKeyService.instance;
    Map<String, dynamic>? storedCloudEnvelope;

    // Default toggle is OFF and skips vault push
    expect(await svc.isEnabled('u1', kvReadOverride: (k) async => kvA[k]), isFalse);
    final skippedPush = await CloudSyncDocVault.encryptAndPush(
      uid: 'u1',
      secrets: const {'quarkCookie': 'secret-123'},
      keyService: svc,
      kvReadOverride: (k) async => kvA[k],
      kvWriteOverride: (k, v) async => kvA[k] = v,
      requestOverride: (m, p, {data, headers}) async => fail('Must not upload when disabled'),
    );
    expect(skippedPush, isFalse);

    // Enable on device A (use lower iterations only in unit test for speed)
    await svc.enableWithNewPassphrase(
      'u1',
      passphrase: 'MyStrongPassword!9',
      iterations: 1000,
      kvWriteOverride: (k, v) async => kvA[k] = v,
    );
    // Raw passphrase must never be persisted locally
    expect(kvA.values.any((v) => v.contains('MyStrongPassword!9')), isFalse);

    final pushed = await CloudSyncDocVault.encryptAndPush(
      uid: 'u1',
      secrets: const {'quarkCookie': 'secret-123', 'traktToken': 'tok-abc'},
      keyService: svc,
      kvReadOverride: (k) async => kvA[k],
      kvWriteOverride: (k, v) async => kvA[k] = v,
      requestOverride: (m, p, {data, headers}) async {
        storedCloudEnvelope = (data as Map)['payload'] as Map<String, dynamic>;
        // Ciphertext must not leak plaintext secret
        expect(storedCloudEnvelope.toString().contains('secret-123'), isFalse);
        expect(storedCloudEnvelope.toString().contains('tok-abc'), isFalse);
        return _resp(200, {'code': '200', 'data': {'version': 1, 'contentHash': 'h1'}}, p);
      },
    );
    expect(pushed, isTrue);
    expect(storedCloudEnvelope, isNotNull);

    // Wrong passphrase on device B throws safely without saving a key
    await expectLater(
      () => CloudSyncDocVault.pullAndDecrypt(
        uid: 'u1',
        keyService: svc,
        passphraseForUnlock: 'WrongPassword!1',
        kvReadOverride: (k) async => kvB[k],
        kvWriteOverride: (k, v) async => kvB[k] = v,
        requestOverride: (m, p, {data, headers}) async => _resp(
          200,
          {'code': '200', 'data': {'exists': true, 'version': 1, 'contentHash': 'h1', 'payload': storedCloudEnvelope}},
          p,
        ),
      ),
      throwsA(isA<E2eeDecryptException>()),
    );
    expect(await svc.loadLocalKey('u1', kvReadOverride: (k) async => kvB[k]), isNull);

    // Matching passphrase unlocks once and caches derived key locally
    final unlocked = await CloudSyncDocVault.pullAndDecrypt(
      uid: 'u1',
      keyService: svc,
      passphraseForUnlock: 'MyStrongPassword!9',
      kvReadOverride: (k) async => kvB[k],
      kvWriteOverride: (k, v) async => kvB[k] = v,
      requestOverride: (m, p, {data, headers}) async => _resp(
        200,
        {'code': '200', 'data': {'exists': true, 'version': 1, 'contentHash': 'h1', 'payload': storedCloudEnvelope}},
        p,
      ),
    );
    expect(unlocked.ok, isTrue);
    expect(unlocked.secrets?['quarkCookie'], 'secret-123');
    expect(unlocked.secrets?['traktToken'], 'tok-abc');
    expect(await svc.loadLocalKey('u1', kvReadOverride: (k) async => kvB[k]), isNotNull);

    // Subsequent pull needs NO passphrase
    final autoUnlocked = await CloudSyncDocVault.pullAndDecrypt(
      uid: 'u1',
      keyService: svc,
      kvReadOverride: (k) async => kvB[k],
      kvWriteOverride: (k, v) async => kvB[k] = v,
      requestOverride: (m, p, {data, headers}) async => _resp(
        200,
        {'code': '200', 'data': {'exists': true, 'version': 1, 'contentHash': 'h1', 'payload': storedCloudEnvelope}},
        p,
      ),
    );
    expect(autoUnlocked.secrets?['quarkCookie'], 'secret-123');
  });

  testWidgets('CloudE2eeSyncCard defaults OFF and requires >=8 char passphrase to enable', (tester) async {
    final kv = <String, String>{};
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CloudE2eeSyncCard(
            userIdOverride: 'u_widget',
            kvReadOverride: (k) async => kv[k],
            kvWriteOverride: (k, v) async => kv[k] = v,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('隐私与历史云端加密同步'), findsOneWidget);
    expect(find.textContaining('已关闭'), findsOneWidget);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(find.text('设置同步加密密钥'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '12345');
    await tester.tap(find.text('确认开启'));
    await tester.pumpAndSettle();
    expect(find.text('密钥长度至少 8 位'), findsOneWidget);
    expect(kv['cloud_sync_e2ee_enabled_u_widget'], isNull);
  });

  testWidgets('CloudE2eeSyncCard unlocks existing remote vault and rejects wrong passphrase', (tester) async {
    final kv = <String, String>{};
    final salt = E2eeSyncKeyService.deriveKey(passphrase: 'salt-seed', salt: Uint8List.fromList(List.filled(16, 1)), iterations: 1).sublist(0, 16);
    final key = E2eeSyncKeyService.deriveKey(passphrase: 'UnlockPass!9', salt: salt, iterations: 1000);
    final envelope = E2eeSyncKeyService.encryptJson(
      const {'schemaVersion': 1},
      key: key,
      salt: salt,
      iterations: 1000,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CloudE2eeSyncCard(
            userIdOverride: 'u_unlock',
            kvReadOverride: (k) async => kv[k],
            kvWriteOverride: (k, v) async => kv[k] = v,
            requestOverride: (method, path, {data, headers}) async => _resp(
              200,
              {'code': '200', 'data': {'exists': true, 'version': 1, 'contentHash': 'vh1', 'payload': envelope}},
              path,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(find.text('输入已有同步密钥'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'WrongPass!0');
    await tester.tap(find.text('解锁并开启'));
    await tester.pumpAndSettle();
    expect(kv['cloud_sync_e2ee_key_u_unlock'], isNull);

    await tester.enterText(find.byType(TextField), 'UnlockPass!9');
    await tester.tap(find.text('解锁并开启'));
    await tester.pumpAndSettle();
    expect(kv['cloud_sync_e2ee_enabled_u_unlock'], 'true');
    expect(kv['cloud_sync_e2ee_key_u_unlock'], isNotNull);
  });

  test('CloudSyncDocVault.encryptAndPush deduplicates via plainDigest and retries once on 409', () async {
    final kv = <String, String>{};
    final svc = E2eeSyncKeyService.instance;
    await svc.enableWithNewPassphrase('u_dedup', passphrase: 'DedupPassword!1', iterations: 1000, kvWriteOverride: (k, v) async => kv[k] = v);
    var putCalls = 0;

    final first = await CloudSyncDocVault.encryptAndPush(
      uid: 'u_dedup',
      secrets: const {'schemaVersion': 1, 'netdisk': {'quark': {'cookie': 'abc'}}},
      keyService: svc,
      kvReadOverride: (k) async => kv[k],
      kvWriteOverride: (k, v) async => kv[k] = v,
      requestOverride: (m, p, {data, headers}) async {
        putCalls++;
        if (putCalls == 1) {
          return _resp(409, {'code': '409', 'data': {'version': 3}}, p);
        }
        return _resp(200, {'code': '200', 'data': {'version': 4, 'contentHash': 'h4'}}, p);
      },
    );
    expect(first, isTrue);
    expect(putCalls, 2);

    // Same plaintext -> zero extra PUT calls (no random-nonce churn!)
    final second = await CloudSyncDocVault.encryptAndPush(
      uid: 'u_dedup',
      secrets: const {'schemaVersion': 1, 'netdisk': {'quark': {'cookie': 'abc'}}},
      keyService: svc,
      kvReadOverride: (k) async => kv[k],
      kvWriteOverride: (k, v) async => kv[k] = v,
      requestOverride: (m, p, {data, headers}) async => fail('Should skip PUT when plainDigest unchanged'),
    );
    expect(second, isFalse);

    // pullAndDecrypt writes canonical plainDigest so re-ordered local map does NOT echo-PUT
    final kvC = <String, String>{};
    await svc.enableWithNewPassphrase('u_echo', passphrase: 'EchoPassword!1', iterations: 1000, kvWriteOverride: (k, v) async => kvC[k] = v);
    final keyC = (await svc.loadLocalKey('u_echo', kvReadOverride: (k) async => kvC[k]))!;
    final envC = E2eeSyncKeyService.encryptJson(
      const {'b': 2, 'a': {'y': 1, 'x': 0}},
      key: keyC.key,
      salt: keyC.salt,
      iterations: keyC.iterations,
    );
    await CloudSyncDocVault.pullAndDecrypt(
      uid: 'u_echo',
      keyService: svc,
      kvReadOverride: (k) async => kvC[k],
      kvWriteOverride: (k, v) async => kvC[k] = v,
      requestOverride: (m, p, {data, headers}) async => _resp(
        200,
        {'code': '200', 'data': {'exists': true, 'version': 2, 'contentHash': 'hc', 'payload': envC}},
        p,
      ),
    );
    final echo = await CloudSyncDocVault.encryptAndPush(
      uid: 'u_echo',
      secrets: const {'a': {'x': 0, 'y': 1}, 'b': 2},
      keyService: svc,
      kvReadOverride: (k) async => kvC[k],
      kvWriteOverride: (k, v) async => kvC[k] = v,
      requestOverride: (m, p, {data, headers}) async => fail('Must not echo-PUT after pulling identical vault'),
    );
    expect(echo, isFalse);
  });
}
