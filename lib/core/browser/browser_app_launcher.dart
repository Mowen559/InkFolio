import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../../presentation/components/unified_import_sheet.dart';
import '../../presentation/dsl/deep_app_host_page.dart';
import '../dsl/dsl_app_repository.dart';
import '../kernel/contribution_registry.dart';

/// 「墨海浏览器」网络链接识别与启动路由器：
/// - 若已安装浏览器小程序规则，则直通打开目标 HTTP(S) 链接；
/// - 若尚未安装，则友好提示用户导入规则或回落系统浏览器打开（绝不静默失败）。
class BrowserAppLauncher {
  BrowserAppLauncher._();

  static const String browserRole = 'browser-provider';
  static const String browserAppId = 'browser-workbench-v3';
  static const String browserDisplayName = '墨海浏览器';

  @visibleForTesting
  static Future<DeepAppPackage?> Function()? resolveAppOverride;

  @visibleForTesting
  static Future<DeepAppPackage?> Function(String appId)? resolveAppByIdOverride;

  @visibleForTesting
  static Future<bool> Function(Uri uri)? launchExternalOverride;

  static bool isHttpUrl(String? raw) {
    if (raw == null) return false;
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed.contains('\n') || trimmed.contains('\r')) {
      return false;
    }
    final lower = trimmed.toLowerCase();
    if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
      return false;
    }
    final uri = Uri.tryParse(trimmed);
    return uri != null && uri.host.isNotEmpty;
  }

  /// 从命令行参数中提取首个合法 HTTP(S) 链接（供桌面端作为可选浏览器拉起时使用）。
  static String? extractHttpUrlFromArgs(List<String> args) {
    for (final raw in args) {
      var trimmed = raw.trim();
      if (trimmed.length >= 2 &&
          ((trimmed.startsWith('"') && trimmed.endsWith('"')) ||
              (trimmed.startsWith("'") && trimmed.endsWith("'")))) {
        trimmed = trimmed.substring(1, trimmed.length - 1).trim();
      }
      if (isHttpUrl(trimmed)) return trimmed;
    }
    return null;
  }

  /// 查询用户是否已安装「墨海浏览器」（优先按 `browser-provider` 角色解析，兼容旧版 ID/名称回退）。
  static Future<DeepAppPackage?> findInstalledBrowserApp() async {
    final override = resolveAppOverride;
    if (override != null) return override();

    final byId = resolveAppByIdOverride ?? DslAppRepository.resolveAppById;
    final roleProviders = ContributionRegistry.instance.providers.listByRole(browserRole, onlyEnabled: true);
    for (final desc in roleProviders) {
      final pkg = await byId(desc.providerId);
      if (pkg != null) return pkg;
    }

    final direct = await byId(browserAppId);
    if (direct != null) {
      return ContributionRegistry.instance.isPackageEnabled(direct.id) ? direct : null;
    }

    for (final app in await DslAppRepository.loadInstalledApps()) {
      if (app.id.startsWith('browser-workbench') ||
          app.name.contains(browserDisplayName)) {
        return ContributionRegistry.instance.isPackageEnabled(app.id) ? app : null;
      }
    }
    return null;
  }

  /// 识别并打开网络链接：已安装规则直达 `墨海浏览器`，未安装则弹出安装/导入引导。
  static Future<bool> openUrl(BuildContext context, String rawUrl) async {
    final clean = rawUrl.trim();
    if (!isHttpUrl(clean)) return false;
    final uri = Uri.parse(clean);

    final pkg = await findInstalledBrowserApp();
    if (!context.mounted) return false;

    if (pkg != null) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => DeepAppHostPage(
            pkg: pkg,
            routeParams: {'initialUrl': clean},
          ),
        ),
      );
      return true;
    }

    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('尚未安装「$browserDisplayName」'),
        content: Text(
          '当前还没有安装「$browserDisplayName」小程序规则，暂时无法在应用内打开链接：\n$clean',
          maxLines: 5,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('cancel'),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('external'),
            child: const Text('系统浏览器打开'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop('import'),
            child: const Text('导入规则'),
          ),
        ],
      ),
    );
    if (!context.mounted) return false;

    if (choice == 'import') {
      await UnifiedImportSheet.show(
        context,
        contextHint: '导入「$browserDisplayName」规则包（.dcapp.json 或口令）即可在应用内打开网页',
      );
      return true;
    }
    if (choice == 'external') {
      final launcher = launchExternalOverride;
      if (launcher != null) return launcher(uri);
      return launchUrl(uri, mode: LaunchMode.externalApplication);
    }
    return false;
  }
}
