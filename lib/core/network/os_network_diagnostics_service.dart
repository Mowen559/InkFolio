import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../agent/local_agent_mcp_server.dart';
import '../player/local_media_proxy_service.dart';
import '../sync/lan_sync_service.dart';
import '../sync/sync_manager.dart';
import 'resilient_dns_resolver.dart';

enum DiagnosticCheckState { ok, warn, fail }

@immutable
class NetworkDiagnosticItem {
  final String id;
  final String label;
  final DiagnosticCheckState state;
  final int? latencyMs;
  final String detail;

  const NetworkDiagnosticItem({
    required this.id,
    required this.label,
    required this.state,
    this.latencyMs,
    required this.detail,
  });
}

@immutable
class NetworkDiagnosticReport {
  final DateTime checkedAt;
  final List<String> activeInterfaces;
  final List<NetworkDiagnosticItem> items;
  final String advice;

  const NetworkDiagnosticReport({
    required this.checkedAt,
    required this.activeInterfaces,
    required this.items,
    required this.advice,
  });

  bool get hasFailure => items.any((e) => e.state == DiagnosticCheckState.fail);

  /// 生成脱敏纯文本诊断报告（自动剔除 Bearer 令牌与 URI 账号密码）。
  String toSanitizedSummary() {
    final buf = StringBuffer()
      ..writeln('DeepCloud 网络诊断报告 (${checkedAt.toIso8601String()})')
      ..writeln('活跃网卡: ${activeInterfaces.isEmpty ? "无" : activeInterfaces.join(", ")}');
    for (final item in items) {
      final ms = item.latencyMs != null ? ' (${item.latencyMs}ms)' : '';
      buf.writeln('- ${item.label}: ${item.state.name.toUpperCase()}$ms · ${sanitizeText(item.detail)}');
    }
    if (advice.trim().isNotEmpty) {
      buf.writeln('建议: ${sanitizeText(advice)}');
    }
    return buf.toString().trimRight();
  }

  static String sanitizeText(String raw) {
    return raw
        .replaceAll(RegExp(r'://[^/\s:@]+:[^/\s@]+@'), '://***:***@')
        .replaceAll(RegExp(r'(Bearer\s+)[A-Za-z0-9._\-]+', caseSensitive: false), r'$1***')
        .replaceAll(RegExp(r'([?&](?:token|key|password|secret)=)[^&\s]+', caseSensitive: false), r'$1***');
  }
}

/// 纯异步、无 ICMP(`ping`) 依赖的网络健康诊断服务。
class OsNetworkDiagnosticsService {
  OsNetworkDiagnosticsService._();
  static final OsNetworkDiagnosticsService instance = OsNetworkDiagnosticsService._();

  @visibleForTesting
  Future<List<String>> Function()? interfacesProbeOverride;
  @visibleForTesting
  Future<NetworkDiagnosticItem> Function()? dnsProbeOverride;
  @visibleForTesting
  Future<NetworkDiagnosticItem> Function()? tlsProbeOverride;
  @visibleForTesting
  Future<NetworkDiagnosticItem> Function()? localEndpointsProbeOverride;

  Future<NetworkDiagnosticReport> runDiagnostics() async {
    final interfaces = await (interfacesProbeOverride?.call() ?? _probeInterfaces());
    final results = await Future.wait<NetworkDiagnosticItem>([
      dnsProbeOverride?.call() ?? _probeDns(),
      tlsProbeOverride?.call() ?? _probeTls(),
      localEndpointsProbeOverride?.call() ?? _probeLocalAndSync(),
    ]);

    final items = <NetworkDiagnosticItem>[
      NetworkDiagnosticItem(
        id: 'nic',
        label: '本机网卡',
        state: interfaces.isNotEmpty ? DiagnosticCheckState.ok : DiagnosticCheckState.fail,
        detail: interfaces.isNotEmpty ? '${interfaces.length} 个活跃接口' : '未检测到可用联网接口',
      ),
      ...results,
    ];

    final advice = _buildAdvice(interfaces, items);
    return NetworkDiagnosticReport(
      checkedAt: DateTime.now(),
      activeInterfaces: interfaces,
      items: items,
      advice: advice,
    );
  }

  Future<List<String>> _probeInterfaces() async {
    try {
      final list = await NetworkInterface.list(includeLoopback: false);
      return [
        for (final nic in list)
          if (nic.addresses.isNotEmpty) '${nic.name}(${nic.addresses.first.address})',
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<NetworkDiagnosticItem> _probeDns() async {
    final sw = Stopwatch()..start();
    try {
      final ips = await ResilientDnsResolver.resolveCandidateIpv4s(
        'www.baidu.com',
        timeout: const Duration(milliseconds: 2500),
      );
      sw.stop();
      if (ips.isEmpty) {
        return NetworkDiagnosticItem(
          id: 'dns',
          label: 'DNS 解析',
          state: DiagnosticCheckState.fail,
          latencyMs: sw.elapsedMilliseconds,
          detail: 'DoH 与系统 DNS 均未返回可用 IP',
        );
      }
      return NetworkDiagnosticItem(
        id: 'dns',
        label: 'DNS 解析',
        state: DiagnosticCheckState.ok,
        latencyMs: sw.elapsedMilliseconds,
        detail: '已解析 ${ips.length} 个节点',
      );
    } catch (e) {
      sw.stop();
      return NetworkDiagnosticItem(
        id: 'dns',
        label: 'DNS 解析',
        state: DiagnosticCheckState.fail,
        latencyMs: sw.elapsedMilliseconds,
        detail: '解析失败: $e',
      );
    }
  }

  Future<NetworkDiagnosticItem> _probeTls() async {
    final sw = Stopwatch()..start();
    SecureSocket? socket;
    try {
      socket = await SecureSocket.connect(
        'www.baidu.com',
        443,
        timeout: const Duration(seconds: 3),
      );
      sw.stop();
      return NetworkDiagnosticItem(
        id: 'tls',
        label: 'HTTPS 握手',
        state: DiagnosticCheckState.ok,
        latencyMs: sw.elapsedMilliseconds,
        detail: 'TLS 通道正常 (${socket.selectedProtocol ?? "HTTPS"})',
      );
    } catch (e) {
      sw.stop();
      return NetworkDiagnosticItem(
        id: 'tls',
        label: 'HTTPS 握手',
        state: DiagnosticCheckState.fail,
        latencyMs: sw.elapsedMilliseconds,
        detail: '连接超时或受代理拦截',
      );
    } finally {
      await socket?.close().catchError((_) {});
    }
  }

  Future<NetworkDiagnosticItem> _probeLocalAndSync() async {
    final activeParts = <String>[
      if (LocalMediaProxyService.instance.isRunning) '媒体代理:${LocalMediaProxyService.instance.port}',
      if (LocalAgentMcpServer.instance.isRunning) 'MCP:${LocalAgentMcpServer.instance.port}',
      if (LanSyncService.instance.isRunning) '局域网:${LanSyncService.instance.port}',
    ];
    final webDavUrl = SyncManager.instance.webDavConfig.url.trim();
    if (webDavUrl.isEmpty) {
      return NetworkDiagnosticItem(
        id: 'endpoints',
        label: '本地与同步',
        state: DiagnosticCheckState.ok,
        detail: activeParts.isEmpty ? '本机核心就绪 · 未配置 WebDAV' : activeParts.join(' · '),
      );
    }
    final uri = Uri.tryParse(webDavUrl);
    if (uri == null || uri.host.isEmpty) {
      return const NetworkDiagnosticItem(
        id: 'endpoints',
        label: '本地与同步',
        state: DiagnosticCheckState.warn,
        detail: 'WebDAV 地址格式无效',
      );
    }
    final sw = Stopwatch()..start();
    Socket? sock;
    try {
      final port = uri.hasPort ? uri.port : (uri.scheme == 'https' ? 443 : 80);
      sock = await Socket.connect(uri.host, port, timeout: const Duration(seconds: 3));
      sw.stop();
      return NetworkDiagnosticItem(
        id: 'endpoints',
        label: '本地与同步',
        state: DiagnosticCheckState.ok,
        latencyMs: sw.elapsedMilliseconds,
        detail: 'WebDAV 端点可达',
      );
    } catch (_) {
      sw.stop();
      return NetworkDiagnosticItem(
        id: 'endpoints',
        label: '本地与同步',
        state: DiagnosticCheckState.warn,
        latencyMs: sw.elapsedMilliseconds,
        detail: 'WebDAV ${uri.host} 暂不可达',
      );
    } finally {
      sock?.destroy();
    }
  }

  String _buildAdvice(List<String> interfaces, List<NetworkDiagnosticItem> items) {
    if (interfaces.isEmpty) return '未检测到活动网卡，请检查 Wi-Fi 或网线连接。';
    final dnsFail = items.any((e) => e.id == 'dns' && e.state == DiagnosticCheckState.fail);
    final tlsFail = items.any((e) => e.id == 'tls' && e.state == DiagnosticCheckState.fail);
    if (dnsFail) return 'DNS 解析异常，建议切换系统 DNS 或检查代理软件 TUN/分流规则。';
    if (tlsFail) return '公网 HTTPS 握手失败，若开启代理请核对端口可用性或系统时间。';
    final warn = items.any((e) => e.state == DiagnosticCheckState.warn);
    if (warn) return '公网连接正常，部分同步端点不可达，请核对 WebDAV 服务状态。';
    return '网络与本地端链路健康，可直接抓取与播放。';
  }
}
