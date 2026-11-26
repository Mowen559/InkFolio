import 'package:flutter/material.dart';
import '../../core/auth/cloud_auth_service.dart';
import '../../core/config/app_settings.dart';
import '../../core/database/app_database.dart';
import '../../core/device/device_profile.dart';
import '../../core/sync/lan_sync_service.dart';
import '../../core/sync/sync_manager.dart';
import '../components/tv_focusable_card.dart';
import 'sync/cloud_auth_subpage.dart';
import 'sync/lan_sync_subpage.dart';
import 'sync/rule_sources_subpage.dart';
import 'sync/webdav_subpage.dart';
import 'sync/agent_bridge_subpage.dart';
import 'sync/app_info_dialog.dart';
import 'sync/feedback_dialog.dart';
import 'rules/hiker_file_export_helper.dart';
import 'rules/hiker_file_import_helper.dart';
import '../../core/agent/local_agent_mcp_server.dart';
import '../../core/device/app_device_info_service.dart';
import '../../core/util/cache_manager_service.dart';

/// 全端协同与数据同步总览 (四行分级导航)
class SyncPage extends StatefulWidget {
  const SyncPage({super.key});

  @override
  State<SyncPage> createState() => _SyncPageState();
}

class _SyncPageState extends State<SyncPage> {
  int _ruleSourceCount = 0;
  String? _activeRuleSourceName;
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
  }

  @override
  void dispose() {
    CloudAuthService.instance.removeListener(_onAuthChanged);
    SyncManager.instance.removeListener(_onSyncManagerChanged);
    AppSettings.instance.removeListener(_onSettingsChanged);
    super.dispose();
  }

  void _onAuthChanged() {
    if (mounted) setState(() {});
  }

  void _onSyncManagerChanged() {
    if (mounted) setState(() {});
  }

  void _onSettingsChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _refreshState() async {
    try {
      final sources = await AppDatabase.instance.getRuleSources();
      final active = await AppDatabase.instance.getActiveRuleSource();
      final dev = await AppDeviceInfoService.instance.getDeviceInfo();
      if (mounted) {
        setState(() {
          _ruleSourceCount = sources.length;
          _activeRuleSourceName = active?.name;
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
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final report = _cacheReport;
        return AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.cleaning_services_rounded, color: Colors.orange),
              SizedBox(width: 8),
              Text('清理缓存'),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('将安全清理临时数据以释放存储空间：', style: TextStyle(color: Theme.of(ctx).hintColor)),
              const SizedBox(height: 12),
              Text('• 图片文件缓存：${report?.formattedImageCache ?? "计算中..."}'),
              Text('• 规则离线快照：${report?.ruleCacheEntries ?? 0} 条'),
              Text('• 其它临时分片：${report?.formattedTempFiles ?? "0 B"}'),
              const SizedBox(height: 12),
              const Text(
                '注：用户的订阅规则、收藏、历史足迹和个人配置将完好保留。',
                style: TextStyle(fontSize: 12, color: Colors.green),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('立即清理'),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) return;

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
      padding: EdgeInsets.symmetric(
        horizontal: isTv ? 28 : 16,
        vertical: isTv ? 18 : 12,
      ),
      children: [
        _buildInfoBanner(theme, isDark, isTv: isTv),
        SizedBox(height: isTv ? 18 : 16),
        _buildCloudAuthTile(theme, isDark),
        SizedBox(height: isTv ? 14 : 12),
        _buildWebDavTile(theme, isDark),
        SizedBox(height: isTv ? 14 : 12),
        _buildRuleSourcesTile(theme, isDark),
        SizedBox(height: isTv ? 14 : 12),
        _buildLanSyncTile(theme, isDark),
        SizedBox(height: isTv ? 14 : 12),
        _buildAgentBridgeTile(),
        SizedBox(height: isTv ? 24 : 20),
        _buildSectionHeader(theme, '界面与浏览偏好', isTv: isTv),
        SizedBox(height: isTv ? 12 : 10),
        _buildHideSearchInputTile(theme, isDark),
        SizedBox(height: isTv ? 24 : 20),
        _buildSectionHeader(theme, '存储与缓存管理', isTv: isTv),
        SizedBox(height: isTv ? 12 : 10),
        _buildHikerImportTile(),
        SizedBox(height: isTv ? 14 : 12),
        _buildHikerExportTile(),
        SizedBox(height: isTv ? 14 : 12),
        _buildCacheTile(theme, isDark),
        SizedBox(height: isTv ? 24 : 20),
        _buildSectionHeader(theme, '关于与支持', isTv: isTv),
        SizedBox(height: isTv ? 12 : 10),
        _buildAppInfoTile(theme, isDark),
        SizedBox(height: isTv ? 14 : 12),
        _buildFeedbackTile(theme, isDark),
        SizedBox(height: isTv ? 32 : 24),
      ],
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(
          '多端协同与中枢设置',
          style: TextStyle(fontSize: isTv ? 20 : 18, fontWeight: FontWeight.bold),
        ),
        centerTitle: false,
      ),
      body: isTv
          ? Align(alignment: Alignment.topCenter, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1080), child: content))
          : content,
    );
  }

  Widget _buildSectionHeader(ThemeData theme, String title, {bool isTv = false}) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Text(
        title,
        style: TextStyle(
          fontSize: isTv ? 15 : 13,
          fontWeight: FontWeight.bold,
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }

  Widget _buildHideSearchInputTile(ThemeData theme, bool isDark) {
    final hide = AppSettings.instance.hideRuleSearchInput;
    final isTv = DeviceProfile.isTv(context);

    Future<void> toggle() async {
      await AppSettings.instance.setHideRuleSearchInput(!hide);
      if (mounted) setState(() {});
    }

    return TvFocusable(
      borderRadius: BorderRadius.circular(14),
      scaleMultiplier: isTv ? 1.03 : 1.01,
      onTap: toggle,
      builder: (context, isFocused) {
        final cardBg = isFocused
            ? (isDark
                ? theme.colorScheme.primary.withAlpha(55)
                : theme.colorScheme.primaryContainer.withAlpha(160))
            : (isDark ? theme.colorScheme.surface : Colors.white);

        final cardBorder = isFocused
            ? Border.all(
                color: theme.colorScheme.primary,
                width: isTv ? 2.5 : 2.0,
              )
            : Border.all(
                color: isDark ? Colors.white12 : Colors.grey.withAlpha(50),
                width: 1.0,
              );

        final titleColor = isFocused
            ? (isDark ? Colors.white : theme.colorScheme.primary)
            : theme.colorScheme.onSurface;

        return Container(
          padding: EdgeInsets.symmetric(
            horizontal: isTv ? 20 : 16,
            vertical: isTv ? 14 : 12,
          ),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(14),
            border: cardBorder,
          ),
          child: Row(
            children: [
              Container(
                padding: EdgeInsets.all(isTv ? 12 : 10),
                decoration: BoxDecoration(
                  color: Colors.purple.withAlpha(isFocused ? 50 : 25),
                  borderRadius: BorderRadius.circular(isTv ? 12 : 10),
                ),
                child: Icon(Icons.search_off_rounded, color: Colors.purple, size: isTv ? 28 : 24),
              ),
              SizedBox(width: isTv ? 16 : 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '隐藏小程序自带搜索框',
                      style: TextStyle(
                        fontSize: isTv ? 17 : 15,
                        fontWeight: isFocused ? FontWeight.bold : FontWeight.w600,
                        color: titleColor,
                      ),
                    ),
                    SizedBox(height: isTv ? 6 : 4),
                    Text(
                      '开启后自动隐藏规则页面自身声明的输入框/搜索组件，全端统一使用顶部常驻搜索栏',
                      style: TextStyle(
                        fontSize: isTv ? 13 : 12,
                        color: isFocused
                            ? theme.colorScheme.onSurface.withAlpha(190)
                            : theme.colorScheme.onSurface.withAlpha(140),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Switch(
                value: hide,
                onChanged: (val) async {
                  await AppSettings.instance.setHideRuleSearchInput(val);
                  if (mounted) setState(() {});
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildHikerImportTile() => _buildNavTile(
        context: context, icon: Icons.folder_zip_outlined, iconColor: Colors.green.shade700,
        title: '小程序包与备份导入', subtitle: '支持墨海云笈 .dcbackup 及原版海阔 .hkzip / .hkpkg / .hiker / .zip / .db 单向导入',
        badgeText: '离线迁移', badgeColor: Colors.green.shade700,
        onTap: () => HikerFileImportHelper.pickAndImportFile(context: context, onImported: _refreshState),
      );

  Widget _buildHikerExportTile() => _buildNavTile(
        context: context, icon: Icons.archive_outlined, iconColor: Colors.teal.shade700,
        title: '墨海云笈全量备份导出', subtitle: '打包规则、历史、收藏与沙箱为专属 .dcbackup，仅支持墨海云笈双端无损互导',
        badgeText: '导出 .dcbackup', badgeColor: Colors.teal.shade700,
        onTap: () => HikerFileExportHelper.exportAndSaveBackup(context: context),
      );

  Widget _buildCacheTile(ThemeData theme, bool isDark) {
    final isScanning = _isScanningCache;
    final isClearing = _isClearingCache;
    final report = _cacheReport;
    final badgeText = isClearing ? '清理中...' : (isScanning ? '扫描中...' : (report?.formattedTotal ?? '0 B'));
    final subtitle = isScanning
        ? '正在计算图片、页面快照与临时文件体积...'
        : (report == null
            ? '统计海报图片、规则页面离线快照与临时分片'
            : '图片 ${report.formattedImageCache} · 快照 ${report.ruleCacheEntries} 条 · 临时分片 ${report.formattedTempFiles}');
    return _buildNavTile(
      context: context,
      icon: Icons.cleaning_services_rounded,
      iconColor: Colors.amber.shade700,
      title: '存储占用与缓存清理',
      subtitle: subtitle,
      badgeText: badgeText,
      badgeColor: (report != null && report.totalBytes > 0) ? Colors.amber.shade800 : Colors.teal,
      onTap: isClearing ? null : _handleClearCache,
    );
  }

  Widget _buildAgentBridgeTile() {
    final enabled = AppSettings.instance.enableAgentMcpServer;
    final running = LocalAgentMcpServer.instance.isRunning;
    final allowLan = AppSettings.instance.enableLanAgentBridge;
    return _buildNavTile(
      context: context,
      icon: Icons.smart_toy_outlined,
      iconColor: enabled ? Colors.deepPurple : Colors.grey,
      title: 'AI 助手与 MCP 网关',
      subtitle: !enabled
          ? 'MCP 模式已完全关闭（未监听端口）'
          : (running
              ? '${allowLan ? "局域网已开放" : "仅本机回环"} (端口 ${LocalAgentMcpServer.instance.port})'
              : '配置本地 MCP 端点、局域网开关与配对令牌'),
      badgeText: !enabled ? '已关闭' : (allowLan ? '局域网' : (running ? '本机活跃' : '待机')),
      badgeColor: !enabled ? Colors.grey : (allowLan ? Colors.deepPurple : (running ? Colors.green : Colors.grey)),
      targetPage: const AgentBridgeSubpage(),
    );
  }

  Widget _buildInfoBanner(ThemeData theme, bool isDark, {bool isTv = false}) => Container(
        padding: EdgeInsets.all(isTv ? 16 : 12),
        decoration: BoxDecoration(
          color: isDark ? Colors.blue.withAlpha(25) : Colors.blue.withAlpha(15),
          borderRadius: BorderRadius.circular(isTv ? 14 : 10),
          border: Border.all(
            color: isDark ? Colors.blue.withAlpha(60) : Colors.blue.withAlpha(40),
            width: isTv ? 1.5 : 1.0,
          ),
        ),
        child: Row(children: [
          Icon(Icons.shield_outlined, size: isTv ? 24 : 20, color: theme.colorScheme.primary),
          SizedBox(width: isTv ? 14 : 10),
          Expanded(child: Text('纯白盒架构与端侧自治：全模块已完全解耦，点击任一项可进入深度设置。',
            style: TextStyle(fontSize: isTv ? 14 : 12, color: theme.colorScheme.onSurface.withAlpha(190)))),
        ]),
      );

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
          await Navigator.push(context, MaterialPageRoute(builder: (_) => targetPage));
          _refreshState();
        }
      },
      builder: (context, isFocused) {
        final cardBg = isFocused
            ? (isDark ? theme.colorScheme.primary.withAlpha(55) : theme.colorScheme.primaryContainer.withAlpha(160))
            : (isDark ? theme.colorScheme.surface : Colors.white);
        final cardBorder = isFocused
            ? Border.all(color: theme.colorScheme.primary, width: isTv ? 2.5 : 2.0)
            : Border.all(color: isDark ? Colors.white12 : Colors.grey.withAlpha(50), width: 1.0);
        final titleColor = isFocused ? (isDark ? Colors.white : theme.colorScheme.primary) : theme.colorScheme.onSurface;
        final chevronColor = isFocused ? theme.colorScheme.primary : theme.colorScheme.onSurface.withAlpha(100);

        return Container(
          padding: EdgeInsets.symmetric(horizontal: isTv ? 20 : 16, vertical: isTv ? 16 : 14),
          decoration: BoxDecoration(color: cardBg, borderRadius: BorderRadius.circular(14), border: cardBorder),
          child: Row(
            children: [
              Container(
                padding: EdgeInsets.all(isTv ? 12 : 10),
                decoration: BoxDecoration(
                  color: iconColor.withAlpha(isFocused ? 50 : 25),
                  borderRadius: BorderRadius.circular(isTv ? 12 : 10),
                ),
                child: Icon(icon, color: iconColor, size: isTv ? 28 : 24),
              ),
              SizedBox(width: isTv ? 16 : 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Flexible(
                        child: Text(title,
                          style: TextStyle(fontSize: isTv ? 17 : 15, fontWeight: isFocused ? FontWeight.bold : FontWeight.w600, color: titleColor),
                          overflow: TextOverflow.ellipsis),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: EdgeInsets.symmetric(horizontal: isTv ? 8 : 6, vertical: isTv ? 3 : 2),
                        decoration: BoxDecoration(
                          color: badgeColor.withAlpha(isFocused ? 45 : 25),
                          borderRadius: BorderRadius.circular(isTv ? 6 : 4),
                          border: Border.all(color: badgeColor.withAlpha(isFocused ? 120 : 70), width: isFocused ? 1.5 : 1.0),
                        ),
                        child: Text(badgeText, style: TextStyle(fontSize: isTv ? 11 : 10, fontWeight: FontWeight.bold, color: badgeColor)),
                      ),
                    ]),
                    SizedBox(height: isTv ? 6 : 4),
                    Text(subtitle,
                      style: TextStyle(fontSize: isTv ? 13 : 12, color: isFocused ? theme.colorScheme.onSurface.withAlpha(190) : theme.colorScheme.onSurface.withAlpha(140)),
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.chevron_right, size: isTv ? 24 : 20, color: chevronColor),
            ],
          ),
        );
      },
    );
  }

  Widget _buildCloudAuthTile(ThemeData theme, bool isDark) {
    final isLoggedIn = CloudAuthService.instance.isLoggedIn;
    return _buildNavTile(
      context: context,
      icon: Icons.cloud_outlined,
      iconColor: Colors.blue,
      title: '云端通行证',
      subtitle: isLoggedIn ? '已登录: ${CloudAuthService.instance.username ?? "用户"}' : '未登录 (点击登录或注册账号)',
      badgeText: isLoggedIn ? '已连接' : '未登录',
      badgeColor: isLoggedIn ? Colors.green : Colors.grey,
      targetPage: const CloudAuthSubpage(),
    );
  }

  Widget _buildWebDavTile(ThemeData theme, bool isDark) {
    final url = SyncManager.instance.webDavConfig.url;
    final hasConfig = url.isNotEmpty;
    return _buildNavTile(
      context: context,
      icon: Icons.storage_outlined,
      iconColor: Colors.orange,
      title: 'WebDAV 私有时光机',
      subtitle: hasConfig ? '已配置: $url' : '未配置私有云 (支持坚果云/AList/群晖)',
      badgeText: hasConfig ? '已配置' : '未开启',
      badgeColor: hasConfig ? Colors.orange : Colors.grey,
      targetPage: const WebDavSubpage(),
    );
  }

  Widget _buildRuleSourcesTile(ThemeData theme, bool isDark) {
    return _buildNavTile(
      context: context,
      icon: Icons.hub_outlined,
      iconColor: Colors.indigo,
      title: '规则仓库与订阅源',
      subtitle: _ruleSourceCount == 0
          ? '纯白盒中立沙箱 (点击添加规则仓库)'
          : '共 $_ruleSourceCount 个仓库 · 当前: ${_activeRuleSourceName ?? "未指定"}',
      badgeText: _ruleSourceCount > 0 ? '$_ruleSourceCount 个仓库' : '未配置',
      badgeColor: _activeRuleSourceName != null ? Colors.indigo : Colors.grey,
      targetPage: const RuleSourcesSubpage(),
    );
  }

  Widget _buildLanSyncTile(ThemeData theme, bool isDark) {
    final isRunning = LanSyncService.instance.isRunning;
    return _buildNavTile(
      context: context,
      icon: Icons.wifi_tethering,
      iconColor: Colors.teal,
      title: '局域网极速互传',
      subtitle: isRunning ? '服务监听中 (端口 ${LanSyncService.instance.port})' : '点对点跨端互传与电视投送',
      badgeText: isRunning ? '运行中' : '未启动',
      badgeColor: isRunning ? Colors.teal : Colors.grey,
      targetPage: const LanSyncSubpage(),
    );
  }

  Widget _buildAppInfoTile(ThemeData theme, bool isDark) => _buildNavTile(
        context: context,
        icon: Icons.info_outline,
        iconColor: Colors.blueAccent,
        title: '应用与设备信息',
        subtitle: _deviceInfo != null
            ? '${_deviceInfo!.osName} ${_deviceInfo!.osVersion} · ${_deviceInfo!.deviceBrand} ${_deviceInfo!.deviceModel}'
            : '点击查看当前应用版本、运行环境与手机品牌型号',
        badgeText: _deviceInfo?.clientVersion ?? 'v1.0.0',
        badgeColor: Colors.blueAccent,
        onTap: () => AppInfoDialog.show(context),
      );

  Widget _buildFeedbackTile(ThemeData theme, bool isDark) => _buildNavTile(
        context: context,
        icon: Icons.feedback_outlined,
        iconColor: Colors.pinkAccent,
        title: '问题反馈与建议',
        subtitle: '对齐发版仓库，提交缺陷工单与功能需求',
        badgeText: '官方工单',
        badgeColor: Colors.pinkAccent,
        onTap: () => FeedbackDialog.show(context),
      );
}
