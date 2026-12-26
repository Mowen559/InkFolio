import 'package:deepcloud_mobile/core/device/device_style_profile.dart';
import 'package:deepcloud_mobile/core/platform/os_device_controls_bridge.dart';
import 'package:deepcloud_mobile/core/platform/os_service_orchestrator.dart';
import 'package:deepcloud_mobile/presentation/pages/workspace/os_control_center_sheet.dart';
import 'package:deepcloud_mobile/presentation/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final controls = OsDeviceControlsBridge.instance;
  final orchestrator = OsServiceOrchestrator.instance;

  setUp(() {
    controls.resetForTesting();
    orchestrator.resetForTesting();
  });

  tearDown(() {
    controls.resetForTesting();
    orchestrator.resetForTesting();
  });

  testWidgets('OsControlCenterSheet shows local services on desktop and lets user toggle them', (tester) async {
    var mcpState = false;
    orchestrator.debugSnapshotOverride = () => [
          OsLocalServiceStatus(id: 'mcp_gateway', label: 'MCP 网关', running: mcpState, port: 18100),
        ];
    orchestrator.debugToggleOverride = (id, next) async => mcpState = next;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.buildDarkTheme(AppTheme.primaryLight, false, false, null, DeviceStyleProfile.windowsDesktop),
        home: Scaffold(
          body: OsControlCenterSheet(controlsBridge: controls, serviceOrchestrator: orchestrator),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('cc_desktop_services_title')), findsOneWidget);
    expect(find.text('MCP 网关'), findsOneWidget);
    expect(find.byKey(const ValueKey('cc_open_files_btn')), findsOneWidget);
    expect(find.byKey(const ValueKey('cc_open_network_btn')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('cc_service_switch_mcp_gateway')));
    await tester.pumpAndSettle();
    expect(mcpState, isTrue);
  });

  testWidgets('OsControlCenterSheet hides desktop services on Mobile and TV profiles', (tester) async {
    for (final profile in [DeviceStyleProfile.mobilePhone, DeviceStyleProfile.tv]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.buildDarkTheme(AppTheme.primaryLight, false, false, null, profile),
          home: Scaffold(
            body: OsControlCenterSheet(controlsBridge: controls, serviceOrchestrator: orchestrator),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('cc_desktop_services_title')), findsNothing);
      expect(find.byKey(const ValueKey('cc_volume_slider')), findsOneWidget);
      expect(find.byKey(const ValueKey('cc_brightness_slider')), findsOneWidget);
    }
  });
}
