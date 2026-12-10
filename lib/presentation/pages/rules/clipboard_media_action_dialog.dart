import 'package:flutter/material.dart';
import '../../../core/dsl/dsl_isolate_executor.dart';
import '../../../core/dsl/dsl_role_dispatcher.dart';
import '../../../core/kernel/contribution_registry.dart';
import '../../../core/market/clipboard_media_link_detector.dart';
import '../../../core/network/http_client.dart';
import '../../../core/toolkits/dsl_app_capability_binding_store.dart';
import '../../../core/toolkits/dsl_capability_install_helper.dart';
import '../../../core/toolkits/netdisk_account_store.dart';
import '../../../core/toolkits/netdisk_share_resolver.dart';
import '../../../domain/dsl/deep_page_models.dart';
import '../../dsl/deep_app_host_page.dart';
import '../player_page.dart';

/// 剪贴板 / 推送框识别到磁力链或网盘分享链接时的自注册调度与安装协调器
class ClipboardMediaActionDialog {
  ClipboardMediaActionDialog._();

  static Future<DeepAppPackage?> findMatchingProviderApp(String role, String protocol) async {
    final cleanProto = protocol.trim().toLowerCase();
    Future<DeepAppPackage?> scanOnce() async {
      final descriptors = ContributionRegistry.instance.providers.listByRole(role, onlyEnabled: true);
      for (final desc in descriptors) {
        final pkg = await DslAppRepository.resolveAppById(desc.providerId);
        if (pkg != null && (cleanProto.isEmpty || DslRoleDispatcher.matchesProtocol(pkg, cleanProto))) {
          return pkg;
        }
      }
      return null;
    }

    final firstPass = await scanOnce();
    if (firstPass != null) return firstPass;
    // 启动首帧竞态（main._initServicesAsync 尚未完成同步）或刚由口令/本地导入尚未重载时，补做一次同步再匹配
    await DslAppRepository.syncContributions();
    return scanOnce();
  }

  static Future<DeepAppPackage?> findSystemUtilityApp() => findMatchingProviderApp('system-utility', '');

  static String _magnetProtocol(String rawUrl) {
    final lower = rawUrl.trim().toLowerCase();
    if (lower.startsWith('thunder://')) return 'thunder';
    if (lower.startsWith('ed2k://')) return 'ed2k';
    return 'magnet';
  }

  static CapabilityRequirement _requirementForNetdisk(ClipboardMediaLinkMatch match) {
    final id = match.providerId.trim().toLowerCase();
    final meta = NetdiskAccountStore.metaOf(id);
    return CapabilityRequirement(
      role: 'netdisk-provider',
      protocol: meta.provider,
      title: '${meta.title}浏览与解析组件',
      description: '用于浏览多集分享文件夹、自动清洗剧集并解析播放',
      keywords: [meta.provider, ...meta.aliases].where((e) => e.trim().length >= 2).toList(),
    );
  }

  static CapabilityRequirement _requirementForMagnet(String protocol) => CapabilityRequirement(
        role: 'magnet-provider',
        protocol: protocol,
        title: '磁力云播与选集组件',
        description: '用于解析磁力/种子全部视频文件并选集边下边播',
        keywords: const ['magnet', '磁力', 'torrent', '种子'],
      );

  static Future<bool> promptAndHandle(
    BuildContext context,
    ClipboardMediaLinkMatch match,
  ) async {
    if (!context.mounted) return false;
    if (match.kind == ClipboardMediaLinkKind.magnet) {
      return _promptMagnet(context, match);
    }
    return _promptNetdisk(context, match);
  }

  static Future<bool> _promptMagnet(BuildContext context, ClipboardMediaLinkMatch match) async {
    final proto = _magnetProtocol(match.url);
    final status = await DslAppCapabilityBindingStore.computeCapabilityStatus('');
    final ready = status['hasMagnet'] == true;
    final providerApp = await findMatchingProviderApp('magnet-provider', proto);
    if (!context.mounted) return false;

    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.bolt_rounded, color: Colors.deepPurple),
            SizedBox(width: 8),
            Expanded(child: Text('检测到磁力资源链接', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold))),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _buildMagnetHint(ready: ready, providerApp: providerApp),
              style: TextStyle(fontSize: 12.5, color: Theme.of(ctx).hintColor),
            ),
            const SizedBox(height: 10),
            SelectableText(match.url, maxLines: 3, style: const TextStyle(fontSize: 12)),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, 'ignore'), child: const Text('忽略')),
          if (!ready) ...[
            if (providerApp != null)
              TextButton(onPressed: () => Navigator.pop(ctx, 'provider'), child: Text('用 ${providerApp.name} 打开'))
            else
              TextButton(onPressed: () => Navigator.pop(ctx, 'builtin'), child: const Text('用内置解析')),
            FilledButton.icon(
              onPressed: () => Navigator.pop(ctx, 'env'),
              icon: const Icon(Icons.tune_rounded, size: 18),
              label: const Text('配置磁力引擎'),
            ),
          ] else if (providerApp != null) ...[
            FilledButton.icon(
              onPressed: () => Navigator.pop(ctx, 'provider'),
              icon: const Icon(Icons.folder_open_rounded, size: 18),
              label: Text('用 ${providerApp.name} 打开'),
            ),
          ] else ...[
            TextButton(onPressed: () => Navigator.pop(ctx, 'builtin'), child: const Text('内置选集解析')),
            FilledButton.icon(
              onPressed: () => Navigator.pop(ctx, 'install'),
              icon: const Icon(Icons.extension_rounded, size: 18),
              label: const Text('安装磁力选集插件'),
            ),
          ],
        ],
      ),
    );

    if (!context.mounted) return false;
    if (action == 'env') {
      final sysApp = await findSystemUtilityApp();
      if (!context.mounted) return true;
      if (sysApp != null) {
        await Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => DeepAppHostPage(pkg: sysApp, initialPage: sysApp.entryPage)),
        );
      } else {
        await _installAndOpenRoleApp(
          context,
          const CapabilityRequirement(
            role: 'system-utility',
            title: '运行环境检测组件',
            description: '用于探测并一键下载安装 Torrest / rqbit 等本地磁力引擎',
            keywords: ['env', 'detector', '运行环境', '磁力'],
          ),
          routeParams: const {},
          matchRole: 'system-utility',
          matchProtocol: '',
        );
      }
      return true;
    }
    if (action == 'provider' && providerApp != null) {
      await _openProviderApp(context, providerApp, {'url': match.url, 'title': '磁力云播'});
      return true;
    }
    if (action == 'install') {
      await _installAndOpenRoleApp(
        context,
        _requirementForMagnet(proto),
        routeParams: {'url': match.url, 'title': '磁力云播'},
        matchRole: 'magnet-provider',
        matchProtocol: proto,
      );
      return true;
    }
    if (action == 'builtin') {
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => PlayerPage(videoUrl: match.url, title: '磁力云播')),
      );
      return true;
    }
    return false;
  }

  static String _buildMagnetHint({
    required bool ready,
    required DeepAppPackage? providerApp,
  }) {
    if (!ready) {
      return '本机暂未检测到运行中或已安装的本地磁力引擎（桌面端需在「运行环境检测」安装 Torrest 或 rqbit）。';
    }
    if (providerApp != null) {
      return '本机磁力引擎已就绪，将使用「${providerApp.name}」解析全部视频文件供选集播放。';
    }
    return '本机磁力引擎已就绪；可从仓库安装磁力选集小程序，或直接用内置解析器列出种子内视频文件。';
  }

  static Future<bool> _promptNetdisk(BuildContext context, ClipboardMediaLinkMatch match) async {
    final cred = await NetdiskAccountStore.getCredential(match.providerId);
    final loggedIn = cred.trim().isNotEmpty;
    final providerApp = await findMatchingProviderApp('netdisk-provider', match.providerId);
    if (!context.mounted) return false;

    final pwdController = TextEditingController(text: match.passcode);
    try {
      final action = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              const Icon(Icons.cloud_done_rounded, color: Colors.blue),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '检测到${match.providerTitle}分享',
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _buildNetdiskHint(match, loggedIn: loggedIn, providerApp: providerApp),
                style: TextStyle(fontSize: 12.5, color: Theme.of(ctx).hintColor),
              ),
              const SizedBox(height: 8),
              SelectableText(match.url, maxLines: 2, style: const TextStyle(fontSize: 12)),
              const SizedBox(height: 10),
              TextField(
                controller: pwdController,
                decoration: const InputDecoration(
                  isDense: true,
                  labelText: '提取码（无密码可留空）',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, 'ignore'), child: const Text('忽略')),
            if (!loggedIn)
              FilledButton(onPressed: () => Navigator.pop(ctx, 'login'), child: const Text('前往登录'))
            else if (providerApp != null) ...[
              TextButton(onPressed: () => Navigator.pop(ctx, 'login'), child: const Text('账号管理')),
              FilledButton.icon(
                onPressed: () => Navigator.pop(ctx, 'provider'),
                icon: const Icon(Icons.folder_open_rounded, size: 18),
                label: Text('用 ${providerApp.name} 打开'),
              ),
            ] else ...[
              TextButton(onPressed: () => Navigator.pop(ctx, 'play'), child: const Text('仅解析单集')),
              FilledButton.icon(
                onPressed: () => Navigator.pop(ctx, 'install'),
                icon: const Icon(Icons.extension_rounded, size: 18),
                label: const Text('安装选集插件'),
              ),
            ],
          ],
        ),
      );

      if (!context.mounted) return false;
      final effectivePasscode = pwdController.text.trim();
      final shareRoute = {
        'url': match.url,
        'pwd': effectivePasscode,
        'passcode': effectivePasscode,
        'title': '${match.providerTitle}分享',
      };
      if (action == 'login') {
        await _openNetdiskAccountsApp(context);
        return true;
      }
      if (action == 'provider' && providerApp != null) {
        await _openProviderApp(context, providerApp, shareRoute);
        return true;
      }
      if (action == 'install') {
        await _installAndOpenRoleApp(
          context,
          _requirementForNetdisk(match),
          routeParams: shareRoute,
          matchRole: 'netdisk-provider',
          matchProtocol: match.providerId,
        );
        return true;
      }
      if (action == 'play') {
        await _resolveAndPlayNetdisk(context, match, effectivePasscode, providerApp: providerApp);
        return true;
      }
      return false;
    } finally {
      pwdController.dispose();
    }
  }

  static String _buildNetdiskHint(
    ClipboardMediaLinkMatch match, {
    required bool loggedIn,
    required DeepAppPackage? providerApp,
  }) {
    if (!loggedIn) {
      return '你尚未登录${match.providerTitle}，请先扫码或网页登录后再浏览或解析。';
    }
    if (providerApp != null) {
      return '将使用「${providerApp.name}」打开目录与多集清洗，避免多集误直播。';
    }
    return '暂未安装${match.providerTitle}选集浏览组件，分享内可能含多集；可从仓库一键安装组件，或先仅解析首个视频。';
  }

  static Future<void> _installAndOpenRoleApp(
    BuildContext context,
    CapabilityRequirement req, {
    required Map<String, dynamic> routeParams,
    required String matchRole,
    required String matchProtocol,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(
      SnackBar(content: Text('正在从已配置仓库检索「${req.title}」...'), duration: const Duration(seconds: 6)),
    );
    var res = await DslCapabilityInstallHelper.installDependencyInPlace(req);
    messenger.removeCurrentSnackBar();
    if (!context.mounted) return;
    if (!res.ok) {
      final manual = await DslCapabilityInstallHelper.showQuickImportDialog(context, targetRequirement: req);
      if (manual == null || !manual.ok) {
        if (manual != null && context.mounted) {
          messenger.showSnackBar(SnackBar(content: Text(manual.message)));
        }
        return;
      }
      res = manual;
    }
    final installedApp = await findMatchingProviderApp(matchRole, matchProtocol);
    if (!context.mounted) return;
    if (installedApp != null) {
      await _openProviderApp(context, installedApp, routeParams);
    } else {
      messenger.showSnackBar(SnackBar(content: Text(res.message)));
    }
  }

  static Future<void> _openProviderApp(
    BuildContext context,
    DeepAppPackage pkg,
    Map<String, dynamic> routeParams,
  ) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DeepAppHostPage(
          pkg: pkg,
          initialPage: pkg.entryPage,
          routeParams: routeParams,
        ),
      ),
    );
  }

  static Future<void> _resolveAndPlayNetdisk(
    BuildContext context,
    ClipboardMediaLinkMatch match,
    String passcode, {
    DeepAppPackage? providerApp,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(
      SnackBar(content: Text('正在通过${match.providerTitle}凭据解析播放地址...'), duration: const Duration(seconds: 8)),
    );
    Map<String, dynamic> res = const {};
    for (final withProtocol in const [true, false]) {
      if ('${res['url'] ?? ''}'.trim().isNotEmpty) break;
      try {
        if (ContributionRegistry.instance.providers.listByRole('stream-resolver', onlyEnabled: true).isNotEmpty) {
          final roleOut = await DslRoleDispatcher.executeCallRole(
            {
              'op': 'callRole',
              'role': 'stream-resolver',
              if (withProtocol) 'protocol': match.providerId,
              'pipeline': 'resolveSharePlay',
              'mode': 'first-success',
              'params': {'url': match.url, 'passcode': passcode, 'pwd': passcode},
              'fallback': null,
            },
            DslIsolateExecutor(),
            bypassCache: true,
          );
          if (roleOut is Map && '${roleOut['url'] ?? ''}'.trim().isNotEmpty) {
            res = Map<String, dynamic>.from(roleOut);
          }
        }
      } catch (_) {}
    }

    if ('${res['url'] ?? ''}'.trim().isEmpty) {
      res = await NetdiskShareResolver.resolveSharePlay(match.url, AppHttpClient.instance.dio, passcode: passcode);
    }
    messenger.removeCurrentSnackBar();
    if (!context.mounted) return;

    var resolvedUrl = '${res['url'] ?? ''}'.trim();
    if (resolvedUrl.isNotEmpty) {
      if (res['headers'] is Map) {
        final hdrs = {
          for (final e in (res['headers'] as Map).entries) '${e.key}': '${e.value}',
        };
        resolvedUrl = NetdiskShareResolver.packHeadersIntoUrl(resolvedUrl, hdrs);
      }
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PlayerPage(
            videoUrl: resolvedUrl,
            sourceUrl: match.url,
            title: '${res['title'] ?? ''}'.trim().isNotEmpty ? '${res['title']}' : match.providerTitle,
          ),
        ),
      );
      return;
    }
    final err = '${res['error'] ?? '未能解析出网盘直链，请确认已登录或链接有效'}'.trim();
    messenger.showSnackBar(
      SnackBar(
        backgroundColor: Colors.orange.shade800,
        content: Text(err),
        action: providerApp != null
            ? SnackBarAction(
                label: '用${providerApp.name}打开',
                textColor: Colors.white,
                onPressed: () {
                  if (context.mounted) {
                    _openProviderApp(context, providerApp, {
                      'url': match.url,
                      'pwd': passcode,
                      'passcode': passcode,
                      'title': '${match.providerTitle}分享',
                    });
                  }
                },
              )
            : null,
      ),
    );
  }

  static Future<void> _openNetdiskAccountsApp(BuildContext context) async {
    final pkg = await DslAppRepository.resolveAppById('toolkit-netdisk-accounts') ??
        await findMatchingProviderApp('stream-resolver', '');
    if (!context.mounted) return;
    if (pkg == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('请先从规则市场安装网盘服务组件')));
      return;
    }
    await _openProviderApp(context, pkg, const {});
  }
}
