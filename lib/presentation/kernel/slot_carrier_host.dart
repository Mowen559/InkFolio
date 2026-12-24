import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/database/app_database.dart';
import '../../core/kernel/contribution_models.dart';
import '../../core/kernel/player_slot_bridge.dart';
import '../../core/kernel/slot_mount_models.dart';
import '../../core/kernel/slot_registry.dart';
import '../../core/kernel/web_bundle_static_server.dart';
import '../dsl/dsl_sidebar_panel_host.dart';
import 'kernel_slot_bar.dart';

/// 插槽渲染作用域：跟踪嵌套深度（上限 `maxSlotDepth = 2`）与调用链，杜绝 A→B→A 无限套娃
class SlotRenderScope extends InheritedWidget {
  final int depth;
  final Set<String> activeChain;

  const SlotRenderScope({
    super.key,
    required this.depth,
    required this.activeChain,
    required super.child,
  });

  static SlotRenderScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SlotRenderScope>();

  bool canEnter(String chainKey) =>
      depth < SlotAndExtensionRegistry.maxSlotDepth && !activeChain.contains(chainKey);

  @override
  bool updateShouldNotify(covariant SlotRenderScope oldWidget) =>
      depth != oldWidget.depth || activeChain != oldWidget.activeChain;
}

/// 四大统一载体（`action` / `dsl` / `hiker` / `webBundle`）安全隔离宿主容器
class SlotCarrierHost extends StatelessWidget {
  final ContributedSlotDescriptor descriptor;
  final Map<String, dynamic> readOnlyContext;
  final VoidCallback? onOpenHikerRule;
  final VoidCallback? onActionTriggered;

  const SlotCarrierHost({
    super.key,
    required this.descriptor,
    this.readOnlyContext = const {},
    this.onOpenHikerRule,
    this.onActionTriggered,
  });

  @override
  Widget build(BuildContext context) {
    final parent = SlotRenderScope.maybeOf(context);
    final chainKey = '${descriptor.slot}::${descriptor.providerId}';
    if (parent != null && !parent.canEnter(chainKey)) {
      debugPrint('[SlotCarrierHost] 阻止循环或超深插槽嵌套: $chainKey (depth=${parent.depth})');
      return const SizedBox.shrink();
    }
    final nextScope = SlotRenderScope(
      depth: (parent?.depth ?? 0) + 1,
      activeChain: {...(parent?.activeChain ?? const <String>{}), chainKey},
      child: _buildCarrier(context),
    );
    return nextScope;
  }

  Widget _buildCarrier(BuildContext context) {
    final effectiveCarrier = (descriptor.carrier == 'action' &&
            (descriptor.entryPage?.trim().isNotEmpty ?? false))
        ? SlotCarrier.dsl
        : SlotCarrier.fromKey(descriptor.carrier);
    return switch (effectiveCarrier) {
      SlotCarrier.dsl => _DslSlotCarrierView(
          descriptor: descriptor,
          readOnlyContext: readOnlyContext,
        ),
      SlotCarrier.hiker => _HikerSlotCarrierView(
          descriptor: descriptor,
          onOpen: onOpenHikerRule,
        ),
      SlotCarrier.webBundle => _WebBundleSlotCarrierView(
          descriptor: descriptor,
          readOnlyContext: readOnlyContext,
        ),
      SlotCarrier.action => ActionChip(
          avatar: Icon(KernelSlotBar.resolveSlotIcon(descriptor.icon), size: 16),
          label: Text(descriptor.label.isNotEmpty ? descriptor.label : descriptor.id),
          onPressed: onActionTriggered,
        ),
    };
  }
}

class _DslSlotCarrierView extends StatelessWidget {
  final ContributedSlotDescriptor descriptor;
  final Map<String, dynamic> readOnlyContext;

  const _DslSlotCarrierView({
    required this.descriptor,
    required this.readOnlyContext,
  });

  @override
  Widget build(BuildContext context) {
    final targetAppId = '${descriptor.target['appId'] ?? ''}'.trim();
    final targetEntryPage =
        (descriptor.entryPage ?? descriptor.target['entryPage']?.toString() ?? '')
            .trim();
    final normalized = (targetAppId.isNotEmpty && targetAppId != descriptor.providerId) ||
            (targetEntryPage.isNotEmpty && targetEntryPage != (descriptor.entryPage ?? ''))
        ? ContributedSlotDescriptor(
            id: descriptor.id,
            providerId: targetAppId.isNotEmpty ? targetAppId : descriptor.providerId,
            slot: descriptor.slot,
            label: descriptor.label,
            icon: descriptor.icon,
            when: descriptor.when,
            order: descriptor.order,
            action: descriptor.action,
            actions: descriptor.actions,
            component: descriptor.component,
            entryPage: targetEntryPage.isNotEmpty ? targetEntryPage : descriptor.entryPage,
            carrier: descriptor.carrier,
            source: descriptor.source,
            target: descriptor.target,
            permissions: descriptor.permissions,
          )
        : descriptor;
    return DslSidebarPanelHost(
      slot: normalized,
      initialContext: readOnlyContext,
      subscribePlayerContext: normalized.slot.startsWith('player.'),
    );
  }
}

class _HikerSlotCarrierView extends StatelessWidget {
  final ContributedSlotDescriptor descriptor;
  final VoidCallback? onOpen;

  const _HikerSlotCarrierView({required this.descriptor, this.onOpen});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: ListTile(
        leading: Icon(KernelSlotBar.resolveSlotIcon(descriptor.icon), color: theme.colorScheme.primary),
        title: Text(descriptor.label.isNotEmpty ? descriptor.label : descriptor.providerId),
        subtitle: const Text('已挂载海阔小程序'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: onOpen,
      ),
    );
  }
}

class _WebBundleSlotCarrierView extends StatefulWidget {
  final ContributedSlotDescriptor descriptor;
  final Map<String, dynamic> readOnlyContext;

  const _WebBundleSlotCarrierView({
    required this.descriptor,
    required this.readOnlyContext,
  });

  @override
  State<_WebBundleSlotCarrierView> createState() => _WebBundleSlotCarrierViewState();
}

class _WebBundleSlotCarrierViewState extends State<_WebBundleSlotCarrierView> {
  String? _entryUrl;
  String? _error;

  @override
  void initState() {
    super.initState();
    _mount();
  }

  Future<void> _mount() async {
    final bundlePath = '${widget.descriptor.target['bundlePath'] ?? ''}'.trim();
    final entryHtml = '${widget.descriptor.target['entryHtml'] ?? 'index.html'}'.trim();
    if (bundlePath.isEmpty) {
      setState(() => _error = '缺少 webBundle 目录路径');
      return;
    }
    try {
      final url = await WebBundleStaticServer.instance.mountBundle(
        rootDir: Directory(bundlePath),
        entryHtml: entryHtml,
      );
      if (!mounted) return;
      setState(() {
        _entryUrl = url;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '静态包挂载失败: $e');
    }
  }

  String _storageKey(String key) => 'slot_bundle:${widget.descriptor.providerId}:$key';

  Future<Map<String, dynamic>> _handleProxiedHttpRequest(
    Map<String, dynamic> payload,
    List<String> perms,
  ) async {
    if (!perms.contains('net.request')) {
      return {'ok': false, 'message': '未授权 net.request'};
    }
    final rawUrl = '${payload['url'] ?? ''}'.trim();
    final uri = Uri.tryParse(rawUrl);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return {'ok': false, 'message': '仅允许 http/https 请求'};
    }
    final method = '${payload['method'] ?? 'GET'}'.trim().toUpperCase();
    const allowedMethods = {'GET', 'POST', 'PUT', 'DELETE', 'HEAD'};
    if (!allowedMethods.contains(method)) {
      return {'ok': false, 'message': '不支持的 HTTP 方法: $method'};
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.openUrl(method, uri).timeout(const Duration(seconds: 10));
      final rawHeaders = payload['headers'];
      if (rawHeaders is Map) {
        rawHeaders.forEach((k, v) {
          final key = '$k'.trim();
          if (key.isNotEmpty) req.headers.set(key, '$v');
        });
      }
      final body = payload['body'];
      if (body != null && method != 'GET' && method != 'HEAD') {
        req.add(utf8.encode(body is String ? body : jsonEncode(body)));
      }
      final resp = await req.close().timeout(const Duration(seconds: 10));
      const maxBytes = 2 * 1024 * 1024;
      final collected = <int>[];
      await for (final chunk in resp) {
        if (collected.length + chunk.length > maxBytes) {
          return {'ok': false, 'message': '响应体超过 2MB 安全上限'};
        }
        collected.addAll(chunk);
      }
      final respHeaders = <String, String>{};
      resp.headers.forEach((name, values) {
        respHeaders[name] = values.join(', ');
      });
      return {
        'ok': true,
        'statusCode': resp.statusCode,
        'headers': respHeaders,
        'body': utf8.decode(collected, allowMalformed: true),
      };
    } catch (e) {
      return {'ok': false, 'message': '请求失败: $e'};
    } finally {
      client.close(force: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 12)),
      );
    }
    final url = _entryUrl;
    if (url == null) return const Center(child: CircularProgressIndicator(strokeWidth: 2));

    final perms = widget.descriptor.permissions;
    return InAppWebView(
      key: ValueKey('web_bundle_${widget.descriptor.providerId}_$url'),
      initialUrlRequest: URLRequest(url: WebUri(url)),
      initialSettings: InAppWebViewSettings(javaScriptEnabled: true, transparentBackground: true),
      onWebViewCreated: (controller) {
        controller.addJavaScriptHandler(
          handlerName: 'mohaiBridge',
          callback: (args) async {
            if (args.isEmpty || args.first is! Map) return {'ok': false, 'message': 'invalid args'};
            final req = Map<String, dynamic>.from(args.first as Map);
            final method = '${req['method'] ?? ''}'.trim();
            final payload = req['payload'] is Map ? Map<String, dynamic>.from(req['payload'] as Map) : const <String, dynamic>{};
            switch (method) {
              case 'getContext':
                return {
                  'ok': true,
                  'data': {
                    ...widget.readOnlyContext,
                    if (perms.contains('player.read')) 'player': PlayerSlotBridge.instance.snapshotNotifier.value.toJson(),
                  },
                };
              case 'player.command':
                final res = await PlayerSlotBridge.instance.dispatchCommand(
                  command: '${payload['command'] ?? ''}',
                  grantedPermissions: perms,
                  payload: payload,
                );
                return {'ok': res.ok, 'message': res.message};
              case 'storage.get':
                if (!perms.contains('storage.isolated')) return {'ok': false, 'message': '未授权 storage.isolated'};
                return {'ok': true, 'data': await AppDatabase.instance.getVar(_storageKey('${payload['key'] ?? ''}'))};
              case 'storage.set':
                if (!perms.contains('storage.isolated')) return {'ok': false, 'message': '未授权 storage.isolated'};
                await AppDatabase.instance.putVar(_storageKey('${payload['key'] ?? ''}'), '${payload['value'] ?? ''}');
                return {'ok': true};
              case 'storage.remove':
                if (!perms.contains('storage.isolated')) return {'ok': false, 'message': '未授权 storage.isolated'};
                await AppDatabase.instance.clearVar(_storageKey('${payload['key'] ?? ''}'));
                return {'ok': true};
              case 'host.openUrl':
                if (!perms.contains('host.openUrl')) return {'ok': false, 'message': '未授权 host.openUrl'};
                final uri = Uri.tryParse('${payload['url'] ?? ''}');
                if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
                  await launchUrl(uri, mode: LaunchMode.externalApplication);
                  return {'ok': true};
                }
                return {'ok': false, 'message': '非法 URL 协议'};
              case 'host.toast':
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${payload['message'] ?? ''}')));
                }
                return {'ok': true};
              case 'http.request':
                return _handleProxiedHttpRequest(payload, perms);
              default:
                return {'ok': false, 'message': '未知桥接方法: $method'};
            }
          },
        );
      },
    );
  }
}
