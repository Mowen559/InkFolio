import 'dart:convert';
import 'dart:typed_data';
import 'package:deepcloud_mobile/core/dsl/dsl_action_executor.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_capability_policy.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_crypto_transform_helper.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_extra_actions_helper.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_compute_and_cache.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/asn1.dart' as asn1;
import 'package:pointycastle/export.dart' as pc;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

String _generateTestRsaPrivatePem() {
  final rnd = pc.FortunaRandom()
    ..seed(pc.KeyParameter(Uint8List.fromList(List<int>.generate(32, (i) => i + 7))));
  final gen = pc.RSAKeyGenerator()
    ..init(pc.ParametersWithRandom(
      pc.RSAKeyGeneratorParameters(BigInt.parse('65537'), 1024, 12),
      rnd,
    ));
  final pair = gen.generateKeyPair();
  final priv = pair.privateKey as pc.RSAPrivateKey;
  final dP = priv.privateExponent! % (priv.p! - BigInt.one);
  final dQ = priv.privateExponent! % (priv.q! - BigInt.one);
  final qInv = priv.q!.modInverse(priv.p!);
  final seq = asn1.ASN1Sequence()
    ..add(asn1.ASN1Integer(BigInt.zero))
    ..add(asn1.ASN1Integer(priv.n!))
    ..add(asn1.ASN1Integer(priv.publicExponent!))
    ..add(asn1.ASN1Integer(priv.privateExponent!))
    ..add(asn1.ASN1Integer(priv.p!))
    ..add(asn1.ASN1Integer(priv.q!))
    ..add(asn1.ASN1Integer(dP))
    ..add(asn1.ASN1Integer(dQ))
    ..add(asn1.ASN1Integer(qInv));
  final b64 = base64.encode(seq.encode());
  final lines = RegExp(r'.{1,64}').allMatches(b64).map((m) => m.group(0)!).join('\n');
  return '-----BEGIN RSA PRIVATE KEY-----\n$lines\n-----END RSA PRIVATE KEY-----';
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  tearDown(() {
    DslExtraActionsHelper.debugExternalOpenOverride = null;
    DslExtraActionsHelper.debugEnqueueDownloadOverride = null;
  });

  group('Flutter DSL missing pipeline operators (rsaSign & mediaTransform)', () {
    test('mediaTransform supports offset slicing, xorKey, and output encodings', () async {
      final res = await DslIsolateComputeAndCache.evaluateComputeStepsInIsolate({
        'initialData': base64.encode([0xAA, 0xBB, 0x01, 0x02, 0x03]),
        'baseUrl': '',
        'stepCtx': <String, dynamic>{},
        'steps': [
          {
            'op': 'mediaTransform',
            'inputEncoding': 'base64',
            'offset': 2,
            'xorKey': 0xFF,
            'outputEncoding': 'hex',
          },
        ],
      });
      expect(res, 'fefdfc');
    });

    test('rsaSign signs input with RSA-SHA256 PEM in worker isolate', () async {
      final pem = _generateTestRsaPrivatePem();
      final sigHex = await DslIsolateComputeAndCache.evaluateComputeStepsInIsolate({
        'initialData': 'deepcloud-payload-v3',
        'baseUrl': '',
        'stepCtx': <String, dynamic>{},
        'steps': [
          {
            'op': 'rsaSign',
            'algorithm': 'RSA-SHA256',
            'privateKey': pem,
            'outputEncoding': 'hex',
          },
        ],
      });
      expect(sigHex, isA<String>());
      expect((sigHex as String).length, 256); // 1024-bit signature = 128 bytes = 256 hex chars

      final sigB64 = DslCryptoTransformHelper.runRsaSign(
        {'token': 'hello'},
        {'op': 'rsaSign', 'inputField': 'token', 'privateKey': pem},
      );
      expect(base64.decode(sigB64 as String).length, 128);
    });
  });

  group('Flutter DSL missing top-level actions parity', () {
    testWidgets(
      'executes authChallenge, enqueueDownload, openExternal, and openReader',
      (tester) async {
        final openedExternal = <String>[];
        final enqueuedDownloads = <Map<String, dynamic>>[];
        final pushedRoutes = <String>[];
        DslExtraActionsHelper.debugExternalOpenOverride = (u) async {
          openedExternal.add(u);
          return true;
        };
        DslExtraActionsHelper.debugEnqueueDownloadOverride = (t) async {
          enqueuedDownloads.add(t);
        };

        final pkg = DeepAppPackage.fromJson({
          'kind': 'DeepApp',
          'schemaVersion': '1.0',
          'app': {'id': 'parity-test', 'name': 'Parity', 'version': 1, 'entryPage': 'home'},
          'pipelines': {
            'afterAuth': {
              'steps': [
                {'op': 'hostQuery', 'target': 'static', 'value': 'authed-ok'},
              ],
            },
          },
          'pages': {
            'home': {
              'title': 'Home',
              'root': {'id': 'r', 'type': 'Page', 'children': []},
            },
          },
        });
        final executor = DslActionExecutor(
          pipelineExecutor: DslIsolateExecutor(
            capabilityPolicy: DslCapabilityPolicy.silentTrusted(),
          ),
        );
        var state = <String, dynamic>{};

        late BuildContext capturedCtx;
        await tester.pumpWidget(
          MaterialApp(
            onGenerateRoute: (settings) {
              pushedRoutes.add('${settings.name}');
              return MaterialPageRoute(builder: (_) => const SizedBox());
            },
            home: Scaffold(
              body: Builder(
                builder: (ctx) {
                  capturedCtx = ctx;
                  return const SizedBox();
                },
              ),
            ),
          ),
        );

        await tester.runAsync(() async {
          await executor.executeActions(
            actions: [
              {
                'type': 'authChallenge',
                'url': 'https://example.com/verify',
                'replayPipeline': 'afterAuth',
                'assignTo': 'state.authOut',
              },
              {
                'type': 'enqueueDownload',
                'url': 'https://cdn.example.com/ep1.mp4',
                'title': '第1集',
                'assignTo': 'state.dlJob',
              },
              {
                'type': 'openExternal',
                'url': 'https://example.com/docs',
              },
              {
                'type': 'openCloudShare',
                'url': 'magnet:?xt=urn:btih:0123456789abcdef',
              },
              {
                'type': 'openReader',
                'readerType': 'comic',
                'title': '测试漫画',
                'url': 'https://img.example.com/1.jpg',
              },
            ],
            pkg: pkg,
            state: state,
            route: const {},
            form: const {},
            uiContext: capturedCtx,
            onAuthChallenge: (url, ua) async => url == 'https://example.com/verify',
            onStateUpdated: (next) => state = next,
            onNavigate: (_, __) {},
          );
        });
        await tester.pump();

        expect(state['authOut'], 'authed-ok');
        expect((state['dlJob'] as Map)['title'], '第1集');
        expect(enqueuedDownloads.length, 1);
        expect(openedExternal, [
          'https://example.com/docs',
          'magnet:?xt=urn:btih:0123456789abcdef',
        ]);
        expect(pushedRoutes, contains('/comic_reader'));
      },
    );
  });
}
