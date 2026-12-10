import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_contract_guard.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolated_script.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_capability_policy.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_credential_broker.dart';
import 'package:deepcloud_mobile/core/toolkits/netdisk_account_store.dart';
import 'package:deepcloud_mobile/core/toolkits/neutral_worker_runtime_bridge.dart';

void main() {
  test('P0 credential references cannot cross application or survive logout', () {
    final protected = DslCredentialBroker.protect({'headers': {'Cookie': 'private-cookie'}}, ['app@version']) as Map;
    expect(protected.toString(), isNot(contains('private-cookie')));
    expect(() => DslCredentialBroker.resolve(protected, 'other@version'), throwsStateError);
    expect((DslCredentialBroker.resolve(protected, 'app@version') as Map)['headers']['Cookie'], 'private-cookie');
    DslCredentialBroker.clear();
    expect(() => DslCredentialBroker.resolve(protected, 'app@version'), throwsStateError);
  });

  test('P0 policy denies default and cannot borrow provider permission', () async {
    final policy = DslCapabilityPolicy(read: (app) async => app == 'provider'
        ? [{'capability': 'network', 'resource': 'http://127.0.0.1:18000'}] : []);
    await expectLater(policy.run('caller', () => policy.run('provider', () =>
        DslCapabilityPolicy.require('network', 'http://127.0.0.1:18000/a'))),
        throwsA(predicate((e) => e.toString().contains('CAPABILITY_DENIED'))));
  });

  test('P0 output validation checks item 21 and field types', () {
    final rows = List.generate(21, (i) => <String, dynamic>{'id': '$i', 'title': 'valid'});
    rows[20]['title'] = null;
    expect(DslContractGuard.output(rows, 'MediaItem[]'), isNotEmpty);
    expect(DslContractGuard.output({'id': 'id', 'title': {}}, 'MediaItem'), isNotEmpty);
  });

  test('P0 script budget rejects oversize input before engine startup', () async {
    await expectLater(DslIsolatedScript.execute('return input;', {}, 'x' * 1048576),
        throwsA(predicate((e) => e.toString().contains('SCRIPT_BUDGET_EXCEEDED'))));
  });

  test('P0 runtime bridges cannot read credentials indirectly without credential grant', () async {
    final hostOnlyPolicy = DslCapabilityPolicy(
      read: (_) async => [
        {'capability': 'host', 'resource': 'toolkit:invoke'},
        {'capability': 'host', 'resource': 'pythonSpider:invoke'},
      ],
    );
    await expectLater(
      hostOnlyPolicy.run(
        'runtime-app',
        () => DslCapabilityPolicy.requireStep({'op': 'hostQuery', 'target': 'toolkit', 'toolkit': 'pythonSpider', 'action': 'invoke'}),
      ),
      throwsA(predicate((e) => e.toString().contains('CAPABILITY_DENIED: credential'))),
    );
    await expectLater(
      hostOnlyPolicy.run('runtime-app', () => NetdiskAccountStore.buildMergedTvboxExtend('')),
      throwsA(predicate((e) => e.toString().contains('CAPABILITY_DENIED: credential'))),
    );
    await expectLater(
      hostOnlyPolicy.run('runtime-app', () => NeutralWorkerRuntimeBridge.executePythonSpider({'action': 'invoke'})),
      throwsA(predicate((e) => e.toString().contains('CAPABILITY_DENIED: credential'))),
    );
  });
}
