import 'dart:convert';
import 'dart:io';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/kernel/custom_slot_models.dart';
import 'package:deepcloud_mobile/core/kernel/slot_mount_models.dart';
import 'package:deepcloud_mobile/core/kernel/web_bundle_manifest.dart';
import 'package:deepcloud_mobile/core/kernel/web_bundle_static_server.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  setUp(() {
    UserCustomSlotStore.instance.resetForTest();
    UserSlotMountStore.instance.resetForTest();
  });

  tearDown(() async {
    UserCustomSlotStore.instance.resetForTest();
    UserSlotMountStore.instance.resetForTest();
    await WebBundleStaticServer.instance.stopForTest();
  });

  test('CustomSlotDefinition normalizes and validates custom.* namespace', () {
    expect(CustomSlotDefinition.normalizeId('My Panel'), 'custom.my_panel');
    expect(CustomSlotDefinition.normalizeId('custom.alpha'), 'custom.alpha');
    expect(CustomSlotDefinition.validateId('custom.quick_panel'), isNull);
    expect(CustomSlotDefinition.validateId('home.widgets'), isNotNull);
    expect(CustomSlotDefinition.validateId('custom.'), isNotNull);
  });

  test('WebBundleManifest accepts net.request and registered custom.* slots', () {
    final beforeManifest = jsonEncode({
      'id': 'demo.bundle',
      'name': 'Demo',
      'slots': [{'slot': 'custom.tools', 'label': 'Tools'}],
      'permissions': ['net.request'],
    });
    expect(WebBundleManifest.parseAndValidate(beforeManifest).manifest, isNull);

    ContributionRegistry.instance.extensions.setCustomSlotNames(['custom.tools']);
    final afterParsed = WebBundleManifest.parseAndValidate(beforeManifest);
    expect(afterParsed.errors, isEmpty);
    expect(afterParsed.manifest?.permissions, ['net.request']);
    expect(afterParsed.manifest?.slots.single.slot, 'custom.tools');
  });

  test('WebBundleStaticServer.unmountBundle invalidates old token URL', () async {
    final tempRoot = await Directory.systemTemp.createTemp('mohai_bundle_srv_');
    addTearDown(() async {
      if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
    });
    final indexFile = File(p.join(tempRoot.path, 'index.html'));
    await indexFile.writeAsString('<h1>ok</h1>');

    final url = await WebBundleStaticServer.instance.mountBundle(rootDir: tempRoot);
    final client = HttpClient();
    try {
      final okReq = await client.getUrl(Uri.parse(url));
      final okResp = await okReq.close();
      expect(okResp.statusCode, HttpStatus.ok);
      await okResp.drain<void>();

      await WebBundleStaticServer.instance.unmountBundle(tempRoot);

      final staleReq = await client.getUrl(Uri.parse(url));
      final staleResp = await staleReq.close();
      expect(staleResp.statusCode, HttpStatus.forbidden);
      await staleResp.drain<void>();
    } finally {
      client.close(force: true);
    }
  });

  test('UserSlotMountStore cleans up unreferenced bundle dirs safely', () async {
    final tempRoot = await Directory.systemTemp.createTemp('mohai_bundles_root_');
    addTearDown(() async {
      if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
    });
    final bundlesRoot = Directory(p.join(tempRoot.path, 'slot_bundles'));
    final bundleDir = Directory(p.join(bundlesRoot.path, 'demo_pkg'));
    await bundleDir.create(recursive: true);
    final outsideDir = Directory(p.join(tempRoot.path, 'outside_dir'));
    await outsideDir.create(recursive: true);

    expect(
      await UserSlotMountStore.cleanupUnreferencedBundleDir(
        outsideDir.path,
        bundlesRootOverride: bundlesRoot,
      ),
      isFalse,
    );
    expect(await outsideDir.exists(), isTrue);

    expect(
      await UserSlotMountStore.cleanupUnreferencedBundleDir(
        bundleDir.path,
        bundlesRootOverride: bundlesRoot,
      ),
      isTrue,
    );
    expect(await bundleDir.exists(), isFalse);
  });

  test('removeCustomSlot cascades mounts and unregisters slot name', () async {
    await UserCustomSlotStore.instance.upsertCustomSlot(
      const CustomSlotDefinition(
        id: 'custom.side_extra',
        label: '侧栏扩展',
        domain: CustomSlotDomainKey.sidebar,
      ),
    );
    expect(
      ContributionRegistry.instance.extensions.acceptsSlotName('custom.side_extra'),
      isTrue,
    );

    await UserSlotMountStore.instance.upsertMount(
      const SlotMountDescriptor(
        id: 'm1',
        providerId: 'demo',
        slot: 'custom.side_extra',
        carrier: SlotCarrier.dsl,
        label: 'Demo',
      ),
    );
    expect(UserSlotMountStore.instance.mounts, hasLength(1));

    await UserCustomSlotStore.instance.removeCustomSlot('custom.side_extra');
    expect(UserSlotMountStore.instance.mounts, isEmpty);
    expect(
      ContributionRegistry.instance.extensions.acceptsSlotName('custom.side_extra'),
      isFalse,
    );
  });
}
