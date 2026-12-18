import 'dart:async';

import 'package:flutter/material.dart';
import '../../presentation/pages/market_page.dart';
import '../toolkits/dsl_capability_install_helper.dart';
import 'dsl_role_dispatcher.dart';

/// 缺失能力底座上报信息
class MissingCapabilityReport {
  final String key;
  final String role;
  final String appId;
  final String displayName;
  final String hostAppId;
  final bool disabled;

  const MissingCapabilityReport({
    required this.key,
    this.role = '',
    this.appId = '',
    required this.displayName,
    this.hostAppId = '',
    this.disabled = false,
  });
}

/// 跨小程序无感知调用下的「缺失能力底座」引导调度器（仅在缺底座或被禁用时去重提示前往安装/启用）
class MissingCapabilityCoordinator {
  MissingCapabilityCoordinator._();
  static final MissingCapabilityCoordinator instance = MissingCapabilityCoordinator._();

  static const Map<String, ({String appId, String role, String title})> _knownApps = {
    'toolkit-tmdb-scraper': (appId: 'toolkit-tmdb-scraper', role: 'metadata-provider', title: '影视元数据刮削'),
    'toolkit-netdisk-resolver': (appId: 'toolkit-netdisk-resolver', role: 'stream-resolver', title: '网盘流媒体解析'),
    'toolkit-netdisk-accounts': (appId: 'toolkit-netdisk-accounts', role: 'pan-search-source', title: '网盘服务与账号'),
    'toolkit-tvbox-live-hub': (appId: 'toolkit-tvbox-live-hub', role: 'catalog-provider', title: 'TVBox 与直播服务'),
    'toolkit-catvod-host': (appId: 'toolkit-catvod-host', role: 'searchable-source', title: '猫源运行服务'),
    'toolkit-python-spider': (appId: 'toolkit-python-spider', role: 'searchable-source', title: 'Python 爬虫运行服务'),
    'toolkit-env-detector': (appId: 'toolkit-env-detector', role: 'system-utility', title: '运行环境检测'),
    'toolkit-series-tracker': (appId: 'toolkit-series-tracker', role: 'tracker-provider', title: '剧集追更服务'),
    'toolkit-bootstrap-hub': (appId: 'toolkit-bootstrap-hub', role: 'system-utility', title: '初始化数据中心'),
    'toolkit-magnet-player': (appId: 'toolkit-magnet-player', role: 'magnet-provider', title: '磁力云播'),
    'toolkit-media-server': (appId: 'toolkit-media-server', role: 'media-server', title: '媒体服务器连接'),
  };

  static const Map<String, String> _roleDefaultAppIds = {
    'metadata-provider': 'toolkit-tmdb-scraper',
    'stream-resolver': 'toolkit-netdisk-resolver',
    'pan-search-source': 'toolkit-netdisk-accounts',
    'catalog-provider': 'toolkit-tvbox-live-hub',
    'tracker-provider': 'toolkit-series-tracker',
    'magnet-provider': 'toolkit-magnet-player',
    'system-utility': 'toolkit-env-detector',
  };

  MissingCapabilityReport? _pending;
  final Set<String> _promptedSessionKeys = <String>{};

  @visibleForTesting
  void resetForTesting() {
    _pending = null;
    _promptedSessionKeys.clear();
  }

  MissingCapabilityReport? get pending => _pending;

  void reportMissingRole(String role, {String callerAppId = ''}) {
    final cleanRole = role.trim();
    if (cleanRole.isEmpty || cleanRole == 'netdisk-provider') return;
    final defaultAppId = _roleDefaultAppIds[cleanRole] ?? '';
    final appMeta = _knownApps[defaultAppId];
    final title = appMeta?.title ?? DslRoleDispatcher.roleDisplayName(cleanRole);
    _pending = MissingCapabilityReport(
      key: defaultAppId.isNotEmpty ? 'app:$defaultAppId' : 'role:$cleanRole',
      role: cleanRole,
      appId: defaultAppId,
      displayName: title,
      hostAppId: callerAppId,
    );
  }

  void reportMissingApp(
    String appId, {
    String callerAppId = '',
    bool disabled = false,
  }) {
    final cleanId = appId.trim();
    if (cleanId.isEmpty) return;
    final meta = _knownApps[cleanId];
    _pending = MissingCapabilityReport(
      key: 'app:$cleanId',
      role: meta?.role ?? '',
      appId: cleanId,
      displayName: meta?.title ?? cleanId,
      hostAppId: callerAppId,
      disabled: disabled,
    );
  }

  MissingCapabilityReport? consumePending() {
    final cur = _pending;
    _pending = null;
    return cur;
  }

  Future<void> maybePromptMissing(
    BuildContext? context, {
    String pipelineName = '',
    String hostAppId = '',
    Future<void> Function(MissingCapabilityReport report)? onOpenInstallOverride,
  }) async {
    final report = consumePending();
    if (report == null) return;
    if (report.role == 'netdisk-provider' || pipelineName.startsWith('load')) return;
    if (context == null || !context.mounted) return;
    if (!_promptedSessionKeys.add(report.key)) return;

    final effectiveHost = hostAppId.isNotEmpty ? hostAppId : report.hostAppId;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;

    messenger.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 5),
        content: Text(
          report.disabled
              ? '「${report.displayName}」能力底座已禁用，请启用或重新安装'
              : '缺少「${report.displayName}」能力底座，请前往导入安装',
        ),
        action: SnackBarAction(
          label: report.disabled ? '去启用' : '去导入安装',
          onPressed: () {
            if (onOpenInstallOverride != null) {
              unawaited(onOpenInstallOverride(report));
              return;
            }
            unawaited(_handleInstallAction(context, report, effectiveHost));
          },
        ),
      ),
    );
  }

  Future<void> _handleInstallAction(
    BuildContext context,
    MissingCapabilityReport report,
    String hostAppId,
  ) async {
    final req = CapabilityRequirement(
      appId: report.appId,
      role: report.role,
      title: report.displayName,
    );
    final res = await DslCapabilityInstallHelper.installDependencyInPlace(
      req,
      hostAppId: hostAppId,
    );
    if (!context.mounted) return;
    if (res.ok) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(res.message)),
      );
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const MarketPage(initialCategory: '能力底座'),
      ),
    );
  }
}
