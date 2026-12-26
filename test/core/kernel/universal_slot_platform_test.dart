import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_models.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/kernel/player_slot_bridge.dart';
import 'package:deepcloud_mobile/core/kernel/slot_mount_models.dart';
import 'package:deepcloud_mobile/core/kernel/slot_registry.dart';
import 'package:deepcloud_mobile/core/kernel/web_bundle_manifest.dart';
import 'package:deepcloud_mobile/core/kernel/web_bundle_static_server.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/kernel/dsl_extension_slot_widget.dart';
import 'package:deepcloud_mobile/presentation/kernel/slot_carrier_host.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _RealLoopbackHttpOverrides extends HttpOverrides {}

void main() {
  setUp(() {
    ContributionRegistry.instance.extensions.clearAllForTest();
    PlayerSlotBridge.instance.resetForTest();
  });

  tearDown(() async {
    ContributionRegistry.instance.extensions.clearAllForTest();
    PlayerSlotBridge.instance.resetForTest();
    await WebBundleStaticServer.instance.stopForTest();
  });

  group('SlotAndExtensionRegistry & app-scoped isolation', () {
    test('accepts expanded host slots and valid app:<id>.<slot> namespaces', () {
      for (final slot in [
        'home.surface',
        'home.widgets',
        'home.quickActions',
        'sidebar.nav',
        'sidebar.panel',
        'player.sidePanel',
        'player.overlay',
        'browser.newTab',
        'browser.toolbar',
      ]) {
        expect(SlotAndExtensionRegistry.isValidSlotName(slot), isTrue, reason: slot);
      }

      expect(SlotAndExtensionRegistry.isValidSlotName('app:demo.header'), isTrue);
      expect(
        SlotAndExtensionRegistry.isValidSlotName(
          SlotAndExtensionRegistry.scopedSlotName('my-app_1', 'card.footer'),
        ),
        isTrue,
      );
      expect(SlotAndExtensionRegistry.isValidSlotName('unknown.slot'), isFalse);
      expect(SlotAndExtensionRegistry.isValidSlotName('app:onlyAppId'), isFalse);
      expect(SlotAndExtensionRegistry.isValidSlotName('app:bad/id.slot'), isFalse);
    });

    test('isolates app-scoped slots and merges author + user tracks sorted by order', () {
      final reg = SlotAndExtensionRegistry();
      reg.registerBundle(
        const ContributionBundle(
          providerId: 'plugin-a',
          slots: [
            ContributedSlotDescriptor(
              id: 's1',
              providerId: 'plugin-a',
              slot: 'app:hostA.actions',
              label: 'A-Author',
              order: 20,
            ),
            ContributedSlotDescriptor(
              id: 'invalid',
              providerId: 'plugin-a',
              slot: 'bad.slot',
              label: 'Dropped',
            ),
          ],
        ),
      );
      reg.setUserMounts([
        const ContributedSlotDescriptor(
          id: 'u1',
          providerId: 'user-pin',
          slot: 'app:hostA.actions',
          label: 'A-User',
          order: 10,
          source: 'user',
          carrier: 'hiker',
        ),
        const ContributedSlotDescriptor(
          id: 'u2',
          providerId: 'user-pin',
          slot: 'app:hostB.actions',
          label: 'B-User',
          order: 5,
          source: 'user',
        ),
      ]);

      final hostA = reg.resolveSlot('app:hostA.actions');
      expect(hostA.map((e) => e.label).toList(), ['A-User', 'A-Author']);

      final hostB = reg.resolveSlot('app:hostB.actions');
      expect(hostB.map((e) => e.label).toList(), ['B-User']);

      expect(reg.allRegisteredSlots.length, 3);
      reg.setSlotEnabled('user-pin::u1', false);
      expect(reg.resolveSlot('app:hostA.actions').map((e) => e.label).toList(), ['A-Author']);
    });
  });

  group('ContributionBundle & SlotMountDescriptor', () {
    test('parses carrier, target, and permissions from contributes.slots', () {
      const pkg = DeepAppPackage(
        id: 'ext.demo',
        name: 'Demo',
        version: 1,
        entryPage: 'home',
        pages: {},
        contributes: {
          'slots': [
            {
              'id': 'panel',
              'slot': 'player.sidePanel',
              'label': '侧栏面板',
              'carrier': 'dsl',
              'target': {'appId': 'ext.demo', 'entryPage': 'side'},
              'permissions': ['player.read', 'player.control'],
            },
            {
              'id': 'quick',
              'slot': 'toolbar.global',
              'label': '默认轻动作',
            },
            {
              'id': 'sidebar_dsl',
              'slot': 'sidebar.panel',
              'label': '自动识别DSL',
              'entryPage': 'sidebar_room',
            },
          ],
        },
      );

      final bundle = ContributionBundle.fromDeepApp(pkg);
      expect(bundle.slots.length, 3);
      expect(bundle.slots[0].carrier, 'dsl');
      expect(bundle.slots[0].source, 'author');
      expect(bundle.slots[0].target['entryPage'], 'side');
      expect(bundle.slots[0].permissions, ['player.read', 'player.control']);
      expect(bundle.slots[1].carrier, 'action');
      expect(bundle.slots[2].carrier, 'dsl');
    });

    test('auto-registers quark browser DeepApp into home, sidebar, and player sidePanel slots', () {
      const browserPkg = DeepAppPackage(
        id: 'browser-workbench-v3',
        name: '墨海浏览器',
        version: 3,
        entryPage: 'home',
        pages: {
          'home': DeepPageDefinition(
            title: '墨海浏览器',
            root: DeepNodeDefinition(
              id: 'bw_root',
              type: 'Page',
              children: [
                DeepNodeDefinition(
                  id: 'mainBrowser',
                  type: 'WebEmbed',
                  props: {'chrome': 'quark'},
                ),
              ],
            ),
          ),
        },
      );

      final bundle = ContributionBundle.fromDeepApp(browserPkg);
      expect(
        bundle.slots.map((s) => s.slot).toList(),
        ['home.surface', 'sidebar.panel', 'player.sidePanel'],
      );
      expect(bundle.slots.every((s) => s.carrier == 'dsl'), isTrue);
      expect(bundle.slots.every((s) => s.target['appId'] == 'browser-workbench-v3'), isTrue);

      const customPkg = DeepAppPackage(
        id: 'browser-custom',
        name: '自定义浏览器',
        version: 1,
        entryPage: 'home',
        contributes: {
          'slots': [
            {'id': 'my_home', 'slot': 'home.surface', 'label': '自定义主页', 'carrier': 'dsl'},
          ],
        },
        pages: {
          'home': DeepPageDefinition(
            title: 'Home',
            root: DeepNodeDefinition(
              id: 'w',
              type: 'WebEmbed',
              props: {'chrome': 'quark'},
            ),
          ),
        },
      );
      final customBundle = ContributionBundle.fromDeepApp(customPkg);
      expect(customBundle.slots.where((s) => s.slot == 'home.surface').length, 1);
      expect(customBundle.slots.first.id, 'my_home');
      expect(customBundle.slots.length, 3);
    });

    test('round-trips SlotMountDescriptor JSON cleanly', () {
      const mount = SlotMountDescriptor(
        id: 'browser-pin',
        providerId: 'mohai-browser',
        slot: 'home.surface',
        carrier: SlotCarrier.dsl,
        label: '墨海浏览器',
        icon: 'public',
        order: 10,
        target: {'appId': 'mohai-browser', 'entryPage': 'home'},
        permissions: ['host.openUrl'],
      );

      final decoded = SlotMountDescriptor.fromJson(mount.toJson());
      expect(decoded.uniqueKey, mount.uniqueKey);
      expect(decoded.carrier, SlotCarrier.dsl);
      expect(decoded.slot, 'home.surface');
      expect(decoded.target['entryPage'], 'home');
      expect(decoded.permissions, ['host.openUrl']);
      expect(SlotCarrier.fromKey('webBundle'), SlotCarrier.webBundle);
      expect(SlotCarrier.fromKey('unknown'), SlotCarrier.action);
    });
  });

  group('PlayerSlotBridge', () {
    test('enforces player.control permission and command allowlist', () async {
      final calls = <String>[];
      final token1 = PlayerSlotBridge.instance.attachHandler((cmd, payload) async {
        calls.add('old:$cmd');
        return true;
      });
      final token2 = PlayerSlotBridge.instance.attachHandler((cmd, payload) async {
        calls.add('$cmd:${payload['positionMs'] ?? ''}');
        return true;
      });
      // Stale token from previous engine must not detach newer handler
      PlayerSlotBridge.instance.detachHandler(token1);

      final denied = await PlayerSlotBridge.instance.dispatchCommand(
        command: 'seek',
        grantedPermissions: const ['player.read'],
        payload: const {'positionMs': 12000},
      );
      expect(denied.ok, isFalse);

      final blocked = await PlayerSlotBridge.instance.dispatchCommand(
        command: 'eval',
        grantedPermissions: const ['player.control'],
      );
      expect(blocked.ok, isFalse);

      final allowed = await PlayerSlotBridge.instance.dispatchCommand(
        command: 'seek',
        grantedPermissions: const ['player.control'],
        payload: const {'positionMs': 12000},
      );
      expect(allowed.ok, isTrue);
      expect(calls, ['seek:12000']);

      PlayerSlotBridge.instance.detachHandler(token2);
      final afterDetach = await PlayerSlotBridge.instance.dispatchCommand(
        command: 'play',
        grantedPermissions: const ['player.control'],
      );
      expect(afterDetach.ok, isFalse);
    });

    test('exposes sanitized metadata and bypasses throttle on media identity change', () {
      const ep1a = PlayerSlotContextSnapshot(
        mediaType: 'video',
        title: '沙丘2 第1集',
        seriesTitle: '沙丘2',
        episodeTitle: '第1集',
        year: '2024',
        coverUrl: 'https://img.example/dune2.jpg',
        detailUrl: 'https://site.example/detail/1',
        externalIds: {'tmdbId': '693134'},
        positionMs: 1000,
      );
      const ep1b = PlayerSlotContextSnapshot(
        mediaType: 'video',
        title: '沙丘2 第1集',
        seriesTitle: '沙丘2',
        episodeTitle: '第1集',
        year: '2024',
        coverUrl: 'https://img.example/dune2.jpg',
        detailUrl: 'https://site.example/detail/1',
        externalIds: {'tmdbId': '693134'},
        positionMs: 1500,
      );
      const ep2 = PlayerSlotContextSnapshot(
        mediaType: 'video',
        title: '沙丘2 第2集',
        seriesTitle: '沙丘2',
        episodeTitle: '第2集',
        positionMs: 0,
      );

      expect(ep1a.mediaIdentityKey, ep1b.mediaIdentityKey);
      expect(ep1a.mediaIdentityKey, isNot(ep2.mediaIdentityKey));

      final json = ep1a.toJson();
      expect(json['seriesTitle'], '沙丘2');
      expect(json['year'], '2024');
      expect(json['externalIds'], {'tmdbId': '693134'});
      expect(json.containsKey('playUrl'), isFalse);
      expect(json.containsKey('headers'), isFalse);
      expect(json.containsKey('cookie'), isFalse);

      PlayerSlotBridge.instance.publishSnapshot(ep1a, force: true);
      PlayerSlotBridge.instance.publishSnapshot(ep1b);
      expect(PlayerSlotBridge.instance.snapshotNotifier.value.positionMs, 1000);

      // Episode switch bypasses throttle immediately
      PlayerSlotBridge.instance.publishSnapshot(ep2);
      expect(PlayerSlotBridge.instance.snapshotNotifier.value.episodeTitle, '第2集');
    });

    test('throttles snapshots unless force is true', () {
      const snap1 = PlayerSlotContextSnapshot(title: 'First', positionMs: 100);
      const snap2 = PlayerSlotContextSnapshot(title: 'First', positionMs: 200);
      const snap3 = PlayerSlotContextSnapshot(title: 'Forced', positionMs: 300);

      PlayerSlotBridge.instance.publishSnapshot(snap1, force: true);
      expect(PlayerSlotBridge.instance.snapshotNotifier.value.positionMs, 100);

      PlayerSlotBridge.instance.publishSnapshot(snap2);
      expect(PlayerSlotBridge.instance.snapshotNotifier.value.positionMs, 100);

      PlayerSlotBridge.instance.publishSnapshot(snap3, force: true);
      expect(PlayerSlotBridge.instance.snapshotNotifier.value.title, 'Forced');
      expect(PlayerSlotBridge.instance.snapshotNotifier.value.toJson()['positionMs'], 300);
    });
  });

  group('WebBundleManifest & WebBundleStaticServer', () {
    test('validates manifest and rejects traversal, native binaries, and bad perms', () {
      final valid = WebBundleManifest.parseAndValidate(jsonEncode({
        'id': 'sample.widget',
        'name': 'Sample Widget',
        'version': '1.2.0',
        'entryHtml': 'dist/index.html',
        'slots': [
          {'slot': 'home.widgets', 'label': '小组件'}
        ],
        'permissions': ['player.read', 'storage.isolated'],
      }));
      expect(valid.errors, isEmpty);
      expect(valid.manifest?.entryHtml, 'dist/index.html');

      final bad = WebBundleManifest.parseAndValidate(jsonEncode({
        'id': '../escape',
        'name': '',
        'entryHtml': '../secret.html',
        'slots': [
          {'slot': 'invalid.slot', 'label': 'x'}
        ],
        'permissions': ['fs.root'],
      }));
      expect(bad.manifest, isNull);
      expect(bad.errors.length, greaterThanOrEqualTo(4));

      expect(WebBundleManifest.validateRelativePath('lib/native.dll'), isNotNull);
      expect(WebBundleManifest.validateRelativePath('bin/tool.so'), isNotNull);
      expect(WebBundleManifest.validateRelativePath('run.exe'), isNotNull);
      expect(WebBundleManifest.validateRelativePath('/etc/passwd'), isNotNull);
      expect(WebBundleManifest.validateRelativePath('a/../../b.html'), isNotNull);
    });

    test('extractZipSafely unpacks valid zip and rejects unsafe zip entries', () async {
      final tmp = await Directory.systemTemp.createTemp('mohai_bundle_test_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      final goodArchive = Archive()
        ..addFile(ArchiveFile.string(
          WebBundleManifest.manifestFileName,
          jsonEncode({
            'id': 'good.bundle',
            'name': 'Good',
            'entryHtml': 'index.html',
            'slots': [
              {'slot': 'player.overlay', 'label': '悬浮层'}
            ],
          }),
        ))
        ..addFile(ArchiveFile.string('index.html', '<h1>ok</h1>'));
      final goodZip = File(p.join(tmp.path, 'good.zip'));
      await goodZip.writeAsBytes(ZipEncoder().encode(goodArchive)!);

      final res = await WebBundleManifest.extractZipSafely(
        zipFile: goodZip,
        bundlesRoot: Directory(p.join(tmp.path, 'bundles')),
      );
      expect(res.errors, isEmpty);
      expect(await File(p.join(res.rootDir!.path, 'index.html')).exists(), isTrue);

      final evilArchive = Archive()
        ..addFile(ArchiveFile.string(WebBundleManifest.manifestFileName, '{}'))
        ..addFile(ArchiveFile.string('../pwn.txt', 'nope'));
      final evilZip = File(p.join(tmp.path, 'evil.zip'));
      await evilZip.writeAsBytes(ZipEncoder().encode(evilArchive)!);

      final evilRes = await WebBundleManifest.extractZipSafely(
        zipFile: evilZip,
        bundlesRoot: Directory(p.join(tmp.path, 'bundles')),
      );
      expect(evilRes.manifest, isNull);
      expect(evilRes.errors, isNotEmpty);
    });

    test('serves bundle over loopback with CSP and blocks bad token / traversal', () async {
      final tmp = await Directory.systemTemp.createTemp('mohai_srv_test_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });
      await File(p.join(tmp.path, 'index.html')).writeAsString('<div>hello</div>');

      final url = await WebBundleStaticServer.instance.mountBundle(rootDir: tmp);
      final uri = Uri.parse(url);
      expect(uri.host, '127.0.0.1');

      await HttpOverrides.runWithHttpOverrides(() async {
        final client = HttpClient();
        try {
          final okReq = await client.getUrl(uri);
          final okResp = await okReq.close();
          expect(okResp.statusCode, HttpStatus.ok);
          expect(okResp.headers.value('content-security-policy'), isNotNull);
          expect(okResp.headers.value('x-content-type-options'), 'nosniff');
          expect(await utf8.decoder.bind(okResp).join(), '<div>hello</div>');

          final badTokenUri = uri.replace(path: '/bundle/wrongtoken/index.html');
          final badTokenResp = await (await client.getUrl(badTokenUri)).close();
          expect(badTokenResp.statusCode, HttpStatus.forbidden);
          await badTokenResp.drain<void>();

          final travUri = Uri(
            scheme: 'http',
            host: uri.host,
            port: uri.port,
            pathSegments: ['bundle', uri.pathSegments[1], '..', 'secret.txt'],
          );
          final travResp = await (await client.getUrl(travUri)).close();
          expect(travResp.statusCode, anyOf(HttpStatus.forbidden, HttpStatus.notFound));
          await travResp.drain<void>();
        } finally {
          client.close(force: true);
        }
      }, _RealLoopbackHttpOverrides());
    });
  });

  group('SlotRenderScope & DslExtensionSlotWidget', () {
    testWidgets('enforces maxSlotDepth=2 and blocks A->B->A cycles', (tester) async {
      const desc = ContributedSlotDescriptor(
        id: 'loop',
        providerId: 'ext-loop',
        slot: 'home.widgets',
        label: 'LoopItem',
        carrier: 'action',
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SlotRenderScope(
              depth: 2,
              activeChain: {'other::x'},
              child: SlotCarrierHost(descriptor: desc),
            ),
          ),
        ),
      );
      expect(find.text('LoopItem'), findsNothing);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SlotRenderScope(
              depth: 1,
              activeChain: {'home.widgets::ext-loop'},
              child: SlotCarrierHost(descriptor: desc),
            ),
          ),
        ),
      );
      expect(find.text('LoopItem'), findsNothing);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SlotRenderScope(
              depth: 1,
              activeChain: {'other::x'},
              child: SlotCarrierHost(descriptor: desc),
            ),
          ),
        ),
      );
      expect(find.text('LoopItem'), findsOneWidget);
    });

    testWidgets('renders emptyFallback placeholder vs hide and honors maxItems/scope', (tester) async {
      ContributionRegistry.instance.extensions.setUserMounts([
        const ContributedSlotDescriptor(
          id: 'i1',
          providerId: 'p1',
          slot: 'app:myApp.footer',
          label: 'Item1',
          order: 1,
        ),
        const ContributedSlotDescriptor(
          id: 'i2',
          providerId: 'p2',
          slot: 'app:myApp.footer',
          label: 'Item2',
          order: 2,
        ),
      ]);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: DslExtensionSlotWidget(
              hostAppId: 'myApp',
              props: {'slot': 'footer', 'scope': 'app', 'maxItems': 1, 'layout': 'row'},
            ),
          ),
        ),
      );
      expect(find.text('Item1'), findsOneWidget);
      expect(find.text('Item2'), findsNothing);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: DslExtensionSlotWidget(
              hostAppId: 'otherApp',
              props: {'slot': 'footer', 'scope': 'app', 'emptyFallback': 'placeholder'},
            ),
          ),
        ),
      );
      expect(find.text('添加扩展插槽'), findsOneWidget);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: DslExtensionSlotWidget(
              hostAppId: 'otherApp',
              props: {'slot': 'footer', 'scope': 'app', 'emptyFallback': 'hide'},
            ),
          ),
        ),
      );
      expect(find.text('添加扩展插槽'), findsNothing);
    });
  });
}
