import 'dart:convert';
import 'package:deepcloud_mobile/core/kernel/bridge_namespace_registry.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_models.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/kernel/host_slot_context_hub.dart';
import 'package:deepcloud_mobile/core/kernel/slot_registry.dart';
import 'package:deepcloud_mobile/core/kernel/web_bundle_bridge_dispatcher.dart';
import 'package:deepcloud_mobile/core/kernel/web_bundle_manifest.dart';
import 'package:deepcloud_mobile/core/kernel/web_bundle_permission_store.dart';
import 'package:deepcloud_mobile/presentation/kernel/kernel_slot_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BridgeNamespaceRegistry & BridgeEventHub', () {
    tearDown(() {
      BridgeNamespaceRegistry.instance.clearCustomForTest(const ['aria2']);
    });

    test('dynamically registered namespace auto-enables manifest permission, fail-closed gating, and dispatch', () async {
      BridgeNamespaceRegistry.instance.register(BridgeNamespaceRegistration(
        namespace: 'aria2',
        requiredPermission: 'download.manage',
        permissionLabel: '托管 Aria2 离线下载内核',
        handler: (action, payload, ctx) async => {
          'ok': true,
          'data': {'action': action, 'providerId': ctx.providerId, 'url': payload['url']},
        },
      ));

      final manifestJson = jsonEncode({
        'id': 'community.aria2.panel',
        'name': 'Aria2 离线下载',
        'version': '1.0.0',
        'slots': [
          {'slot': 'toolbar.global', 'label': '下载器'}
        ],
        'permissions': ['download.manage', 'host.toast'],
      });
      final parsed = WebBundleManifest.parseAndValidate(manifestJson);
      expect(parsed.errors, isEmpty);
      expect(parsed.manifest!.permissions, contains('download.manage'));

      expect(WebBundlePermissionStore.isSensitive('download.manage'), isTrue);
      expect(WebBundlePermissionStore.labelOf('download.manage'), contains('Aria2'));
      expect(
        WebBundlePermissionStore.instance.effectivePermissions('community.aria2.panel', const ['download.manage', 'host.toast']),
        equals(['host.toast']),
      );

      const unauth = WebBundleBridgeDispatcher(
        providerId: 'community.aria2.panel',
        permissions: ['host.toast'],
      );
      final denied = await unauth.dispatch('aria2.addUri', const {'url': 'https://example.com/a.mp4'});
      expect(denied['ok'], isFalse);
      expect('${denied['message']}', contains('download.manage'));

      const auth = WebBundleBridgeDispatcher(
        providerId: 'community.aria2.panel',
        permissions: ['host.toast', 'download.manage'],
      );
      final okRes = await auth.dispatch('aria2.addUri', const {'url': 'https://example.com/a.mp4'});
      expect(okRes['ok'], isTrue);
      expect((okRes['data'] as Map)['providerId'], 'community.aria2.panel');
      expect((okRes['data'] as Map)['action'], 'addUri');
    });

    test('BridgeEventHub broadcasts authorized envelopes to subscribers', () async {
      final received = <BridgeEventEnvelope>[];
      final sub = BridgeEventHub.instance.stream.listen(received.add);
      try {
        BridgeEventHub.instance.emit(
          eventName: 'aria2Progress',
          payload: const {'percent': 42},
          requiredPermission: 'download.manage',
        );
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(received.length, 1);
        expect(received.first.eventName, 'aria2Progress');
        expect(received.first.payload['percent'], 42);
      } finally {
        await sub.cancel();
      }
    });
  });

  group('Reserved slots maturity & real context delivery', () {
    tearDown(() {
      ContributionRegistry.instance.extensions.clearAllForTest();
      HostSlotContextHub.instance.resetForTest();
    });

    test('slotMaturity distinguishes active mounted slots vs planned placeholders', () {
      for (final active in const ['toolbar.global', 'detail.actions', 'home.widgets', 'home.quickActions', 'browser.newTab']) {
        expect(SlotAndExtensionRegistry.slotMaturity(active), 'active');
      }
      for (final planned in const ['file.contextMenu', 'media.pipeline.segment', 'media.pipeline.manifest']) {
        expect(SlotAndExtensionRegistry.slotMaturity(planned), 'planned');
      }
    });

    testWidgets('KernelSlotBar renders zero footprint when empty and passes host+local context when mounted', (tester) async {
      HostSlotContextHub.instance.updateHostContext(surface: 'detail', currentRuleId: 'rule_1', currentRuleTitle: '测试源');

      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: KernelSlotBar(slotName: 'detail.actions', evalContext: {'title': '流浪地球'}),
        ),
      ));
      expect(find.byType(TextButton), findsNothing);

      ContributionRegistry.instance.extensions.registerBundle(const ContributionBundle(
        providerId: 'demo.detail.ext',
        slots: [
          ContributedSlotDescriptor(
            id: 'btn1',
            providerId: 'demo.detail.ext',
            slot: 'detail.actions',
            label: r'搜影评 ${title}',
            carrier: 'action',
            action: {'type': 'toast', 'message': 'ok'},
          ),
        ],
      ));
      ContributionRegistry.instance.notifyListeners();
      await tester.pump();

      expect(find.text('搜影评 流浪地球'), findsOneWidget);
    });
  });
}
