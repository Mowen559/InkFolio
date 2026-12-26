import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/sync/secret_vault_bundle_adapter.dart';
import 'package:deepcloud_mobile/core/toolkits/netdisk_account_store.dart';

void main() {
  test('exports netdisk/Trakt/WebDAV only and strictly strips platform auth tokens', () async {
    final kv = <String, String>{
      'trakt_session_v1': jsonEncode({'accessToken': 'tk_1', 'expiresAtMs': 5000}),
      'sys_webdav_config': jsonEncode({'url': 'https://dav.example.com', 'username': 'u', 'password': 'p', 'remoteDir': '/dc'}),
      'cloud_token': 'MUST_NOT_EXPORT',
      'cloud_refresh_token': 'MUST_NOT_EXPORT',
      'cloud_device_ec_keypair': 'MUST_NOT_EXPORT',
    };
    final exported = await SecretVaultBundleAdapter.exportLocalSecrets(
      kvReader: (k) async => kv[k],
      netdiskLoader: () async => {
        'quark': const NetdiskAccountRecord(provider: 'quark', cookie: 'q=1', accountName: 'Alice', updatedAtMs: 100),
        'baidu': const NetdiskAccountRecord(provider: 'baidu'),
      },
    );
    expect(exported.toString().contains('MUST_NOT_EXPORT'), isFalse);
    expect((exported['netdisk'] as Map).containsKey('quark'), isTrue);
    expect((exported['netdisk'] as Map).containsKey('baidu'), isFalse);
    expect((exported['trakt'] as Map)['accessToken'], 'tk_1');
    expect((exported['webdav'] as Map)['url'], 'https://dav.example.com');
  });

  test('LWW merge keeps newer local netdisk/Trakt credentials and ignores forbidden keys', () async {
    final savedNetdisk = <String, String>{};
    final kv = <String, String>{
      'trakt_session_v1': jsonEncode({'accessToken': 'local_newer', 'expiresAtMs': 9000}),
    };
    final res = await SecretVaultBundleAdapter.mergeDecryptedSecrets(
      {
        'cloud_token': 'INJECTED_FORBIDDEN',
        'netdisk': {
          'quark': {'cookie': 'old_cookie', 'accountName': 'A', 'updatedAtMs': 50},
          'aliyun': {'cookie': 'new_ali', 'accountName': 'B', 'updatedAtMs': 200},
        },
        'trakt': {'accessToken': 'remote_older', 'expiresAtMs': 1000},
        'webdav': {'url': 'https://dav.new', 'username': 'u2', 'password': 'p2', 'remoteDir': '/h'},
      },
      kvReader: (k) async => kv[k],
      kvWriter: (k, v) async => kv[k] = v,
      netdiskLoader: () async => {
        'quark': const NetdiskAccountRecord(provider: 'quark', cookie: 'newer_q', accountName: 'A', updatedAtMs: 100),
      },
      netdiskSaver: (p, c, n) async => savedNetdisk[p] = c,
    );
    expect(kv.containsKey('cloud_token'), isFalse);
    expect(res.netdiskRestored, 1);
    expect(savedNetdisk.containsKey('quark'), isFalse);
    expect(savedNetdisk['aliyun'], 'new_ali');
    expect(res.traktRestored, isFalse);
    expect(res.webdavRestored, isTrue);
    expect(jsonDecode(kv['sys_webdav_config']!)['url'], 'https://dav.new');
  });
}
