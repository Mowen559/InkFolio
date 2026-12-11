import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_audio_queue_builder.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_contract_guard.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_episode_play_resolver.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolated_script.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_capability_policy.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_credential_broker.dart';
import 'package:deepcloud_mobile/core/player/hiker_media_action.dart';
import 'package:deepcloud_mobile/core/toolkits/netdisk_account_store.dart';
import 'package:deepcloud_mobile/core/toolkits/netdisk_share_resolver.dart';
import 'package:deepcloud_mobile/core/toolkits/neutral_worker_runtime_bridge.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_capability_dialog.dart';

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

  test('同应用同能力同意一次后刷新与并发其他动作免重复弹窗，且不同能力并发写入互不覆盖', () async {
    final store = <String, List<Map<String, dynamic>>>{};
    var promptCount = 0;
    final policy = DslCapabilityPolicy(
      read: (app) async => List<Map<String, dynamic>>.from(store[app] ?? const []),
      write: (app, grants) async => store[app] = List<Map<String, dynamic>>.from(grants),
      prompt: (app, capability, resource) async {
        promptCount++;
        await Future<void>.delayed(const Duration(milliseconds: 10));
        return true;
      },
    );

    await policy.run('biecuile-shell-template@v1', () async {
      await Future.wait([
        DslCapabilityPolicy.require('host', 'mediaCatalog:query'),
        DslCapabilityPolicy.require('host', 'toolkit:enrichDetail'),
        DslCapabilityPolicy.require('credential', 'netdisk:use'),
      ]);
      // 模拟刷新后再次触发同能力下的其他资源
      await DslCapabilityPolicy.require('host', 'toolkit:trending');
      await DslCapabilityPolicy.require('credential', 'netdisk:statuses');
    });

    expect(promptCount, equals(2));
    final saved = store['biecuile-shell-template@v1']!;
    expect(saved.any((g) => g['capability'] == 'host' && g['resource'] == '*'), isTrue);
    expect(saved.any((g) => g['capability'] == 'credential' && g['resource'] == '*'), isTrue);
  });

  test('formatDslCapabilityLabels 返回规范中文能力名称、应用名称与范围说明', () {
    final hostLabels = formatDslCapabilityLabels('biecuile-shell-template@abc', 'host', 'mediaCatalog:query');
    expect(hostLabels.appName, '影客影视框架');
    expect(hostLabels.capabilityName, '宿主能力调用');
    expect(hostLabels.resourceName, '片单目录查询');

    final netLabels = formatDslCapabilityLabels('custom-app@1', 'network', 'https://api.example.com');
    expect(netLabels.capabilityName, '网络请求访问');
    expect(netLabels.resourceName, '访问网络地址（https://api.example.com）');
  });

  test('夸克 Base64 JSON 播放令牌可正确识别解包并走网盘解析，绝不作为本地文件透传', () async {
    final tokenJson = jsonEncode({
      'providerId': 'quark',
      'shareId': '5e8540319cd4',
      'fileId': '95edcee5567642c6a8e8bb97b88e6966',
      'playToken': jsonEncode({
        'fid': '95edcee5567642c6a8e8bb97b88e6966',
        'shareFidToken': '8c9cf9ec168069e29e3fe8ab10463018',
        'shareId': '5e8540319cd4',
        'stoken': 'xJMq80mq8vp31HSN6wma/hjs67zhCJMs4BbuJdRjTkM=',
      }),
    });
    final b64Token = base64Encode(utf8.encode(tokenJson));

    final decoded = NetdiskShareResolver.tryDecodeNetdiskToken(b64Token);
    expect(decoded, isNotNull);
    expect(decoded!.providerId, 'quark');
    expect(decoded.shareUrl, 'https://pan.quark.cn/s/5e8540319cd4');
    expect(decoded.fid, '95edcee5567642c6a8e8bb97b88e6966');
    expect(decoded.shareFidToken, '8c9cf9ec168069e29e3fe8ab10463018');
    expect(decoded.stoken, 'xJMq80mq8vp31HSN6wma/hjs67zhCJMs4BbuJdRjTkM=');
    expect(DslEpisodePlayResolver.needsDslResolution(b64Token), isTrue);
    expect(needsHikerVideoResolution(b64Token), isTrue);

    DslEpisodePlayResolver.debugBareNetdiskResolverOverride = (raw) async => {
      'url': 'https://dl-pc.quark.cn/stream.mp4',
    };
    addTearDown(() => DslEpisodePlayResolver.debugBareNetdiskResolverOverride = null);
    final resolved = await DslEpisodePlayResolver.resolveSingleUrl(b64Token, pageParams: null);
    expect(resolved?.url, 'https://dl-pc.quark.cn/stream.mp4');
  });

  test('DslAudioQueueBuilder.isAudioPlayback 识别音乐直链、music 类型与网盘音频令牌', () {
    expect(
      DslAudioQueueBuilder.isAudioPlayback(
        act: {'mediaType': 'music'},
        scope: const {},
        streamUrl: '',
        candidateUrls: const [],
      ),
      isTrue,
    );
    expect(
      DslAudioQueueBuilder.isAudioPlayback(
        act: const {},
        scope: const {},
        streamUrl: 'https://cdn.example.com/jj/%E6%B1%9F%E5%8D%97.flac?token=1',
        candidateUrls: const [],
      ),
      isTrue,
    );
    final audioToken = base64Encode(utf8.encode(jsonEncode({
      'providerId': 'quark',
      'shareId': 'abc',
      'fileId': '123',
      'name': '林俊杰 - 江南.mp3',
    })));
    expect(
      DslAudioQueueBuilder.isAudioPlayback(
        act: const {},
        scope: const {},
        streamUrl: audioToken,
        candidateUrls: const [],
      ),
      isTrue,
    );
    expect(
      DslAudioQueueBuilder.isAudioPlayback(
        act: const {},
        scope: const {},
        streamUrl: 'https://cdn.example.com/movie.mp4',
        candidateUrls: const [],
      ),
      isFalse,
    );
  });
}
