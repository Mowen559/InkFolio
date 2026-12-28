import 'package:flutter/material.dart';
import '../../core/auth/cloud_auth_service.dart';
import '../../core/config/app_settings.dart';
import '../../core/config/appearance_config_service.dart';
import '../../core/config/download_preferences.dart';
import '../../core/config/player_kernel_preferences.dart';
import '../../core/device/device_profile.dart';
import '../../core/guide/feature_guide_anchor_registry.dart';
import '../../core/sync/lan_sync_service.dart';
import '../../core/sync/sync_manager.dart';
import '../components/tv_focusable_card.dart';
import '../theme/liquid_glass_style.dart';
import 'sync/cloud_auth_subpage.dart';
import 'sync/lan_sync_subpage.dart';
import 'sync/sync_domain_status_card.dart';
import 'sync/webdav_subpage.dart';
import 'sync/agent_bridge_subpage.dart';
import 'sync/aggregation_settings_section.dart';
import 'sync/rule_repo_settings_tile.dart';
import 'sync/rule_search_input_settings_section.dart';
import 'sync/appearance_settings_sheet.dart';
import 'sync/app_info_dialog.dart';
import 'sync/app_update_tile.dart';
import 'sync/contact_us_tile.dart';
import 'sync/data_bootstrap_tile.dart';
import 'sync/developer_workbench_tile.dart';
import 'sync/sponsor_author_tile.dart';
import 'sync/storage_cache_section.dart';
import 'sync/user_agreement_tile.dart';
import 'sync/workspace_extensions_settings_tile.dart';
import 'sync/player_kernel_settings_tile.dart';
import 'rules/hiker_file_export_helper.dart';
import 'rules/hiker_file_import_helper.dart';
import '../../core/agent/local_agent_mcp_server.dart';
import '../../core/device/app_device_info_service.dart';
import '../../core/util/cache_manager_service.dart';
import 'downloads_page.dart';
import 'workspace/os_control_center_sheet.dart';
import 'settings/cache_detail_dialog.dart';
import 'settings/download_settings_sheet.dart';

/// 全端协同与数据同步总览 (四行分级导航)
class SyncPage extends StatefulWidget {
  const SyncPage({super.key});

  @override
  State<SyncPage> createState() => _SyncPageState();
}

class _SyncPageState extends State<SyncPage> {
  AppDeviceInfo? _deviceInfo;
  CacheReport? _cacheReport;
  bool _isScanningCache = false;
  bool _isClearingCache = false;

  @override
  void initState() {
    super.initState();
    _refreshState();
    CloudAuthService.instance.addListener(_onAuthChanged);
    SyncManager.instance.addListener(_onSyncManagerChanged);
    AppSettings.instance.addListener(_onSettingsChanged);
    DownloadPreferences.instance.addListener(_onSettingsChanged);
    PlayerKernelPreferences.instance.ensureLoaded();
  }

  @override
  void dispose() {
    CloudAuthService.instance.removeListener(_onAuthChanged);
    SyncManager.instance.removeListener(_onSyncManagerChanged);
    AppSettings.instance.removeListener(_onSettingsChanged);
    DownloadPreferences.instance.removeListener(_onSettingsChanged);
    super.dispose();
  }

  void _onAuthChanged() { if (mounted) setState(() {}); }
  void _onSyncManagerChanged() { if (mounted) setState(() {}); }
  void _onSettingsChanged() { if (mounted) setState(() {}); }

  Future<void> _refreshState() async {
    try {
      final dev = await AppDeviceInfoService.instance.getDeviceInfo();
      if (mounted) {
        setState(() {
          _deviceInfo = dev;
        });
      }
    } catch (_) {}
    _refreshCacheReport();
  }

  Future<void> _refreshCacheReport() async {
    if (!mounted) return;
    setState(() => _isScanningCache = true);
    try {
      final report = await CacheManagerService.instance.getCacheReport();
      if (mounted) {
        setState(() {
          _cacheReport = report;
          _isScanningCache = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isScanningCache = false);
    }
  }

  Future<void> _handleClearCache() async {
    final confirmed = await CacheDetailDialog.show(
      context,
      report: _cacheReport,
      onChanged: _refreshCacheReport,
    );
    if (!confirmed || !mounted) return;

    setState(() => _isClearingCache = true);
    final scaffoldMessenger = ScaffoldMessenger.of(context);
    try {
      final oldSize = _cacheReport?.formattedTotal ?? '部分';
      await CacheManagerService.instance.clearAllCaches();
      await _refreshCacheReport();
      if (mounted) {
        scaffoldMessenger.showSnackBar(
          SnackBar(
            content: Text('已成功清理 $oldSize 缓存数据'),
            duration: const Duration(seconds: 2),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        scaffoldMessenger.showSnackBar(
          SnackBar(content: Text('清理缓存失败: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isClearingCache = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isTv = DeviceProfile.isTv(context);

    final content = ListView(
      cacheExtent: 1200,
      padding: EdgeInsets.symmetric(
          horizontal: isTv ? 28 : 16, vertical: isTv ? 18 : 12),
      children: [
        _buildCloudAuthTile(theme, isDark),
        SizedBox(height: isTv ? 14 : 12),
        _buildWebDavTile(theme, isDark),
        SizedBox(height: isTv ? 14 : 12),
        _buildLanSyncTile(theme, isDark),
        SizedBox(height: isTv ? 14 : 12),
        _buildAgentBridgeTile(),
        SizedBox(height: isTv ? 14 : 12),
        SyncDomainStatusCard(
          isBusy: SyncManager.instance.isSyncing,
          onSyncNow: () => SyncManager.instance.syncAll(),
        ),
        SizedBox(height: isTv ? 24 : 20),
        _buildSectionHeader(theme, '外观与偏好', isTv: isTv),
        SizedBox(height: isTv ? 12 : 10),
        RuleRepoSettingsTile(tileBuilder: _buildNavTile),
        SizedBox(height: isTv ? 14 : 12),
        RuleSearchInputSettingsSection(isDark: isDark),
        SizedBox(height: isTv ? 14 : 12),
        AggregationSettingsSection(isDark: isDark),
        SizedBox(height: isTv ? 14 : 12),
        const AppearanceSettingsTile(),
        SizedBox(height: isTv ? 14 : 12),
        AutoPlaySettingsTile(isDark: isDark),
        SizedBox(height: isTv ? 14 : 12),
        PlayerKernelSettingsTile(isDark: isDark),
        SizedBox(height: isTv ? 14 : 12),
        WorkspaceExtensionsSettingsTile(isDark: isDark),
        SizedBox(height: isTv ? 14 : 12),
        const OsControlCenterTile(),
        SizedBox(height: isTv ? 24 : 20),
        _buildSectionHeader(theme, '存储与缓存管理', isTv: isTv),
        SizedBox(height: isTv ? 12 : 10),
        StorageCacheSection(
          cacheReport: _cacheReport,
          isScanningCache: _isScanningCache,
          isClearingCache: _isClearingCache,
          onImportBackup: () => HikerFileImportHelper.pickAndImportFile(
              context: context, onImported: _refreshState),
          onExportBackup: () =>
              HikerFileExportHelper.exportAndSaveBackup(context: context),
          onManageCache: _handleClearCache,
          onOpenDownloads: () async {
            await Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const DownloadsPage()));
            _refreshCacheReport();
          },
          downloadSettingsSummary:
              '${DownloadPreferences.instance.maxConcurrentTasks}任务 · ${DownloadPreferences.instance.hlsSegmentThreads}线程',
          onOpenDownloadSettings: () => DownloadSettingsSheet.show(context),
        ),
        SizedBox(height: isTv ? 24 : 20),
        _buildSectionHeader(theme, '关于', isTv: isTv),
        SizedBox(height: isTv ? 12 : 10),
        _buildAppInfoTile(theme, isDark),
        SizedBox(height: isTv ? 14 : 12),
        _buildFeatureGuideTile(),
        SizedBox(height: isTv ? 14 : 12),
        DataBootstrapTile(isDark: isDark),
        SizedBox(height: isTv ? 14 : 12),
        AppUpdateTile(isDark: isDark),
        SizedBox(height: isTv ? 14 : 12),
        ContactUsTile(isDark: isDark),
        SizedBox(height: isTv ? 14 : 12),
        SponsorAuthorTile(isDark: isDark),
        SizedBox(height: isTv ? 14 : 12),
        UserAgreementTile(isDark: isDark),
        SizedBox(height: isTv ? 14 : 12),
        DeveloperWorkbenchTile(isDark: isDark),
        SizedBox(height: isTv ? 32 : 24),
      ],
    );

    return Scaffold(
      appBar: AppBar(
        title: Text('多端协同与中枢设置',
            style: TextStyle(
                fontSize: isTv ? 20 : 18, fontWeight: FontWeight.bold)),
        centerTitle: false,
      ),
      body: isTv
          ? Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1080),
                  child: content))
          : content,
    );
  }

  Widget _buildSectionHeader(ThemeData theme, String title, {bool isTv = false}) => Padding(
        padding: const EdgeInsets.only(left: 4),
        child: Text(title,
            style: TextStyle(fontSize: isTv ? 15 : 13, fontWeight: FontWeight.bold, color: theme.colorScheme.primary)),
      );

  Widget _buildAgentBridgeTile() {
    final enabled = AppSettings.instance.enableAgentMcpServer;
    final running = LocalAgentMcpServer.instance.isRunning;
    final allowLan = AppSettings.instance.enableLanAgentBridge;
    return FeatureGuideAnchor(
      anchorId: FeatureGuideAnchors.settingsAgentMcp,
      child: _buildNavTile(
        context: context,
        icon: Icons.smart_toy_outlined,
        iconColor: enabled ? Colors.deepPurple : Colors.grey,
        title: 'AI 助手与 MCP 网关',
        subtitle: !enabled
            ? '未启用'
            : (running
                ? '${allowLan ? "局域网已开放" : "仅本机活跃"} · ${LocalAgentMcpServer.instance.port}'
                : '点击配置本地桥接'),
        badgeText:
            !enabled ? '已关闭' : (allowLan ? '局域网' : (running ? '本机活跃' : '待机')),
        badgeColor: !enabled
            ? Colors.grey
            : (allowLan
                ? Colors.deepPurple
                : (running ? Colors.green : Colors.grey)),
        targetPage: const AgentBridgeSubpage(),
      ),
    );
  }

  Widget _buildNavTile({
    required BuildContext context,
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
    required String badgeText,
    required Color badgeColor,
    Widget? targetPage,
    VoidCallback? onTap,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isTv = DeviceProfile.isTv(context);

    return TvFocusable(
      borderRadius: BorderRadius.circular(14),
      scaleMultiplier: isTv ? 1.03 : 1.01,
      onTap: () async {
        if (onTap != null) {
          onTap();
        } else if (targetPage != null) {
          await Navigator.push(
              context, MaterialPageRoute(builder: (_) => targetPage));
          _refreshState();
        }
      },
      builder: (context, isFocused) {
        final glass = AppearanceConfigService.instance.liquidGlassEnabled;
        final hasWallpaper = AppearanceConfigService.instance.hasCustomBackground;
        final radius = BorderRadius.circular(20);
        final cardBg = isFocused
            ? (isDark
                ? theme.colorScheme.primary.withAlpha(55)
                : theme.colorScheme.primaryContainer.withAlpha(160))
            : (isDark ? theme.colorScheme.surface : Colors.white);
        final decoration = isFocused
            ? BoxDecoration(
                color: cardBg,
                borderRadius: radius,
                border: Border.all(
                  color: theme.colorScheme.primary,
                  width: isTv ? 2.5 : 2.0,
                ),
              )
            : LiquidGlassStyle.surfaceDecoration(
                brightness: theme.brightness,
                accent: theme.colorScheme.primary,
                borderRadius: radius,
                fallbackColor: cardBg,
                fallbackBorderColor: isDark ? Colors.white12 : Colors.grey.withAlpha(40),
                liquidGlass: glass || hasWallpaper,
              );
        final titleColor = isFocused
            ? (isDark ? Colors.white : theme.colorScheme.primary)
            : theme.colorScheme.onSurface;
        final chevronColor = isFocused
            ? theme.colorScheme.primary
            : theme.colorScheme.onSurface.withAlpha(100);

        return LiquidGlassStyle.wrapFrosted(
          enabled: !isFocused && (glass || hasWallpaper),
          borderRadius: radius,
          padding: EdgeInsets.symmetric(
              horizontal: isTv ? 20 : 16, vertical: isTv ? 16 : 14),
          decoration: decoration,
          child: Row(
            children: [
              Container(
                width: isTv ? 44 : 36,
                height: isTv ? 44 : 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: iconColor.withOpacity(glass ? 0.90 : 0.14),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  icon,
                  color: glass ? Colors.white : iconColor,
                  size: isTv ? 24 : 19,
                ),
              ),
              SizedBox(width: isTv ? 16 : 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                          fontSize: isTv ? 17 : 15,
                          fontWeight:
                              isFocused ? FontWeight.bold : FontWeight.w600,
                          color: titleColor),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    SizedBox(height: isTv ? 5 : 3),
                    Text(
                      subtitle,
                      style: TextStyle(
                          fontSize: isTv ? 13 : 12,
                          color: isFocused
                              ? theme.colorScheme.onSurface.withAlpha(190)
                              : theme.colorScheme.onSurface.withAlpha(140)),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: EdgeInsets.symmetric(
                    horizontal: isTv ? 9 : 7, vertical: isTv ? 4 : 3),
                decoration: BoxDecoration(
                  color: badgeColor.withAlpha(isFocused ? 40 : 22),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(badgeText,
                    style: TextStyle(
                        fontSize: isTv ? 11.5 : 11,
                        fontWeight: FontWeight.w600,
                        color: badgeColor)),
              ),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right_rounded,
                  size: isTv ? 24 : 20, color: chevronColor),
            ],
          ),
        );
      },
    );
  }

  Widget _buildCloudAuthTile(ThemeData theme, bool isDark) {
    final auth = CloudAuthService.instance;
    final isLoggedIn = auth.isLoggedIn;
    final offlineOnly = auth.isOfflineOnlyMode;
    return _buildNavTile(
      context: context,
      icon: Icons.cloud_outlined,
      iconColor: Colors.blue,
      title: '云端通行证',
      subtitle: isLoggedIn
          ? '已登录: ${auth.username ?? "用户"}'
          : (offlineOnly ? '离线模式 · 点击切换账号' : '未登录'),
      badgeText: isLoggedIn ? '已连接' : (offlineOnly ? '离线模式' : '未登录'),
      badgeColor: isLoggedIn ? Colors.green : Colors.grey,
      targetPage: const CloudAuthSubpage(),
    );
  }

  Widget _buildWebDavTile(ThemeData theme, bool isDark) {
    final cfg = SyncManager.instance.webDavConfig;
    final url = cfg.url;
    final hasConfig = url.isNotEmpty;
    final cloudDeleted = SyncManager.instance.syncState.isCloudDeleted ||
        (SyncManager.instance.lastSyncResult?.cloudDeleted ?? false);
    return _buildNavTile(
      context: context,
      icon: cloudDeleted ? Icons.warning_amber_rounded : Icons.storage_outlined,
      iconColor: cloudDeleted ? Colors.deepOrange : Colors.orange,
      title: 'WebDAV 私有时光机',
      subtitle: cloudDeleted
          ? '检测到云端备份文件已被删除，请进入处理'
          : (hasConfig
              ? '已配置: $url · ${cfg.wifiOnly ? "仅Wi-Fi自动" : "不限网络"}'
              : '未配置私有云'),
      badgeText: cloudDeleted ? '云端已删除' : (hasConfig ? '已配置' : '未开启'),
      badgeColor: cloudDeleted
          ? Colors.deepOrange
          : (hasConfig ? Colors.orange : Colors.grey),
      targetPage: const WebDavSubpage(),
    );
  }

  Widget _buildLanSyncTile(ThemeData theme, bool isDark) {
    final isRunning = LanSyncService.instance.isRunning;
    return _buildNavTile(
      context: context,
      icon: Icons.wifi_tethering,
      iconColor: Colors.teal,
      title: '局域网极速互传',
      subtitle: isRunning
          ? '服务监听中 (端口 ${LanSyncService.instance.port})'
          : '点对点跨端互传与电视投送',
      badgeText: isRunning ? '运行中' : '未启动',
      badgeColor: isRunning ? Colors.teal : Colors.grey,
      targetPage: const LanSyncSubpage(),
    );
  }

  Widget _buildFeatureGuideTile() => _buildNavTile(
        context: context,
        icon: Icons.auto_awesome_outlined,
        iconColor: Colors.indigo,
        title: '新手功能引导',
        subtitle: '小程序导入与操作教程',
        badgeText: '交互教程',
        badgeColor: Colors.indigo,
        onTap: () {
          if (Navigator.of(context).canPop()) {
            Navigator.of(context).popUntil((route) => route.isFirst);
          }
          FeatureGuideAnchorRegistry.instance.requestStartGuide();
        },
      );

  Widget _buildAppInfoTile(ThemeData theme, bool isDark) => _buildNavTile(
      context: context,
      icon: Icons.info_outline,
      iconColor: Colors.blueAccent,
      title: '应用与设备信息',
      subtitle: _deviceInfo != null
          ? '${_deviceInfo!.osName} ${_deviceInfo!.osVersion} · ${_deviceInfo!.deviceBrand} ${_deviceInfo!.deviceModel}'
          : '查看版本与设备详情',
      badgeText: _deviceInfo?.clientVersion ?? 'v1.0.0',
      badgeColor: Colors.blueAccent,
      onTap: () => AppInfoDialog.show(context));
}
