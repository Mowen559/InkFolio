import 'package:deepcloud_mobile/core/device/device_style_profile.dart';
import 'package:deepcloud_mobile/core/network/os_network_diagnostics_service.dart';
import 'package:deepcloud_mobile/core/platform/os_service_orchestrator.dart';
import 'package:deepcloud_mobile/presentation/pages/workspace/os_network_diagnostics_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final diag = OsNetworkDiagnosticsService.instance;
  final orchestrator = OsServiceOrchestrator.instance;

  tearDown(() {
    diag.interfacesProbeOverride = null;
    diag.dnsProbeOverride = null;
    diag.tlsProbeOverride = null;
    diag.localEndpointsProbeOverride = null;
    orchestrator.resetForTesting();
  });

  test('diagnostics runs async without ICMP and sanitizes credentials in exported report', () async {
    diag.interfacesProbeOverride = () async => ['eth0(192.168.1.10)'];
    diag.dnsProbeOverride = () async => const NetworkDiagnosticItem(
          id: 'dns',
          label: 'DNS 解析',
          state: DiagnosticCheckState.ok,
          latencyMs: 12,
          detail: '已解析 2 个节点',
        );
    diag.tlsProbeOverride = () async => const NetworkDiagnosticItem(
          id: 'tls',
          label: 'HTTPS 握手',
          state: DiagnosticCheckState.fail,
          latencyMs: 3001,
          detail: 'https://user:secretpass@example.com?token=abc123456 Bearer supersecret999',
        );
    diag.localEndpointsProbeOverride = () async => const NetworkDiagnosticItem(
          id: 'endpoints',
          label: '本地与同步',
          state: DiagnosticCheckState.ok,
          detail: '本机就绪',
        );

    final report = await diag.runDiagnostics();
    expect(report.hasFailure, isTrue);
    final txt = report.toSanitizedSummary();
    expect(txt.contains('secretpass'), isFalse);
    expect(txt.contains('abc123456'), isFalse);
    expect(txt.contains('supersecret999'), isFalse);
    expect(txt.contains('***'), isTrue);
  });

  testWidgets('OsNetworkDiagnosticsSheet displays latency pills cleanly', (tester) async {
    diag.interfacesProbeOverride = () async => ['wlan0(10.0.0.2)'];
    diag.dnsProbeOverride = () async => const NetworkDiagnosticItem(
          id: 'dns',
          label: 'DNS 解析',
          state: DiagnosticCheckState.ok,
          latencyMs: 15,
          detail: '正常',
        );
    diag.tlsProbeOverride = () async => const NetworkDiagnosticItem(
          id: 'tls',
          label: 'HTTPS 握手',
          state: DiagnosticCheckState.ok,
          latencyMs: 42,
          detail: 'TLS 正常',
        );
    diag.localEndpointsProbeOverride = () async => const NetworkDiagnosticItem(
          id: 'endpoints',
          label: '本地与同步',
          state: DiagnosticCheckState.ok,
          detail: '就绪',
        );

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: OsNetworkDiagnosticsSheet())),
    );
    await tester.pumpAndSettle();

    expect(find.text('15ms'), findsOneWidget);
    expect(find.text('42ms'), findsOneWidget);
    expect(find.text('复制脱敏报告'), findsOneWidget);
  });

  test('OsServiceOrchestrator hides desktop services on Mobile and TV profiles', () async {
    expect(orchestrator.snapshot(profile: DeviceStyleProfile.mobilePhone), isEmpty);
    expect(orchestrator.snapshot(profile: DeviceStyleProfile.tv), isEmpty);

    final toggled = <String, bool>{};
    orchestrator.debugToggleOverride = (id, running) async => toggled[id] = running;

    final desktopList = orchestrator.snapshot(profile: DeviceStyleProfile.windowsDesktop);
    expect(desktopList.length, 3);

    await orchestrator.setServiceRunning('mcp_gateway', true, profile: DeviceStyleProfile.windowsDesktop);
    expect(toggled['mcp_gateway'], isTrue);
  });
}
