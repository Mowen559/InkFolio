import 'dart:async';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;
import 'core/config/app_directory_resolver.dart';
import 'core/agent/agent_action_handlers.dart';
import 'core/agent/agent_context_registry.dart';
import 'core/agent/agent_media_bridge.dart';
import 'core/agent/agent_server_lifecycle.dart';
import 'core/agent/app_command_bus.dart';
import 'core/agent/native_agent_bridge.dart';
import 'core/cache/rule_page_cache_lifecycle.dart';
import 'core/bootstrap/app_startup_coordinator.dart';
import 'core/bootstrap/data_bootstrap_coordinator.dart';
import 'core/bootstrap/startup_performance_trace.dart';
import 'core/database/app_database.dart';
import 'core/dsl/dsl_isolate_executor.dart';
import 'core/config/app_settings.dart';
import 'core/config/appearance_config_service.dart';
import 'core/config/community_support_links.dart';
import 'core/config/sponsor_config_service.dart';
import 'core/engine/bridge/engine_filesystem_bridge.dart';
import 'core/logging/error_log_service.dart';
import 'core/market/os_file_open_coordinator.dart';
import 'core/navigation/safe_navigator.dart';
import 'core/network/http_client.dart';
import 'core/network/hybrid_cookie_bridge.dart';
import 'core/sync/lan_sync_service.dart';
import 'core/sync/sync_manager.dart';
import 'core/auth/cloud_auth_service.dart';
import 'core/auth/cloud_auth_vault_store.dart';
import 'core/device/device_profile.dart'; import 'core/device/device_style_profile.dart'; import 'core/device/tv_edition_profile.dart';
import 'core/platform/os_device_controls_bridge.dart';
import 'core/platform/os_theme_bridge.dart';
import 'core/engine/python/python_runtime_loader.dart';
import 'core/toolkits/capability_base_registry.dart';
import 'core/toolkits/source_enhancement_bridges.dart';
import 'core/toolkits/lan_rpc_host_helper.dart';
import 'core/toolkits/neutral_lan_rpc_bridge.dart';
import 'core/player/audio_service.dart';
import 'core/player/dlna_dmr_service.dart';
import 'core/player/floating_overlay_focus_bridge.dart';
import 'core/player/image_enhancement_service.dart';
import 'core/player/local_media_proxy_router.dart';
import 'core/player/local_media_proxy_service.dart';
import 'core/player/video_pip_manager.dart';
import 'core/player/warm_player_slot.dart';
import 'presentation/theme/app_theme.dart';
import 'presentation/theme/app_wallpaper_backdrop.dart';
import 'presentation/theme/system_ui_style_helper.dart';
import 'presentation/pages/home_page.dart';
import 'presentation/pages/detail_page.dart';
import 'presentation/pages/player_page.dart';
import 'presentation/pages/search_page.dart';
import 'presentation/dsl/dsl_preview_page.dart';
import 'presentation/pages/rules/editor/deep_app_studio_guide_dialog.dart';
import 'presentation/pages/rules/hiker_draft_preview_page.dart';
import 'presentation/pages/rules/hiker_rule_editor_page.dart';
import 'presentation/pages/rules_manager_page.dart';
import 'presentation/pages/sync_page.dart';
import 'presentation/pages/favorites_history_page.dart';
import 'presentation/pages/downloads_page.dart';
import 'presentation/pages/market_page.dart';
import 'presentation/pages/novel_reader_page.dart';
import 'presentation/pages/comic_reader_page.dart';
import 'presentation/pages/audio_stage_page.dart';
import 'presentation/toolkits/lan_pairing_dialog.dart';
import 'presentation/toolkits/widget_repo_hub_page.dart';
import 'domain/models/rule.dart';
import 'domain/models/rule_item.dart';
import 'presentation/components/device_simulator_wrapper.dart';
import 'presentation/components/os_screen_dimmer_overlay.dart';
import 'presentation/components/tv_remote_input_host.dart';
import 'presentation/components/global_video_pip_overlay.dart';
import 'presentation/components/global_audio_bar.dart';
import 'presentation/components/cloud_login_gate.dart';
import 'presentation/components/app_startup_gate.dart';
import 'presentation/components/user_agreement_gate.dart';
import 'presentation/components/post_update_changelog_gate.dart';
import 'presentation/dsl/together_stage_launcher.dart';

final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

void main([List<String> args = const []]) async {
  WidgetsFlutterBinding.ensureInitialized();
  final startupTrace = StartupPerformanceTrace.instance..start();
  startupTrace.mark(StartupMetricStage.mainEntry);
  NativeAgentBridge.enqueueStartupArgs(args);
  LocalMediaProxyRouter.instance.captureOriginalSystemProxy();
  unawaited(LocalMediaProxyRouter.instance.refreshSystemProxy());
  unawaited(DeviceStyleProfileResolver.warmUp());
  PaintingBinding.instance.imageCache.maximumSize = TvEditionProfile.imageCacheMaxSize;
  PaintingBinding.instance.imageCache.maximumSizeBytes = TvEditionProfile.imageCacheMaxBytes;

  // 全局 HTTP 覆盖：穿透自签/过期证书并注入浏览器默认 UA（确保 CachedNetworkImage/Image.network 不被图床 403/HandshakeException 拦截）
  HttpOverrides.global = DeepCloudHttpOverrides();

  // 0. 全局异常过滤器 (彻底防御 QuickJS 引擎后台析构微任务中 JSValue released 或网络图片 403 防盗链引起的非阻断性抖动)
  FlutterError.onError = (FlutterErrorDetails details) {
    final expStr = details.exceptionAsString();
    if (expStr.contains('JSValue released') ||
        expStr.contains('HttpException: Invalid response: status=403') ||
        details.library == 'image resource service') {
      return; // 优雅静默网络图片防盗链或失效异常，由图片组件的 fallback/errorWidget 自动兜底渲染占位图
    }
    ErrorLogService.instance
        .logError('[FlutterError] $expStr', details.exception, details.stack);
    FlutterError.presentError(details);
  };
  WidgetsBinding.instance.platformDispatcher.onError = (error, stack) {
    final errStr = error.toString();
    if (errStr.contains('JSValue released') ||
        errStr.contains('HttpException: Invalid response: status=403')) {
      return true; // 拦截并吞没已释放 JS 上下文的跨线程微任务回调或图片 403 异常，杜绝 Unhandled Exception
    }
    ErrorLogService.instance.logError('[UnhandledError]', error, stack);
    return false;
  };

  // 0.5 桌面平台同步装配 SQLite FFI 数据库驱动 (确保主 Isolate 唯一所有权并先于首帧初始化)
  AppDatabase.claimPrimaryIsolate();
  AppDatabase.ensureFfiInitialized();

  // 1. 初始化跨平台多媒体播放器底层内核 (libmpv)
  try {
    MediaKit.ensureInitialized();
  } catch (e, stack) {
    debugPrint('MediaKit.ensureInitialized failed: $e\n$stack');
  }

  // 挂载退出清理：关闭软件窗口或进程分离时自动清理所有小程序页面快照缓存
  RulePageCacheLifecycle.attachExitCleanup();

  // 零等待瞬间拉起 UI 首帧，确保窗口瞬间在屏幕上呈现
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  NativeAgentBridge.instance.init();
  registerDefaultAgentActions(
      bus: AppCommandBus.instance, navigatorKey: rootNavigatorKey);
  AgentMediaBridge.attachToAudioService();
  AudioService.instance.addListener(AgentMediaBridge.syncAudioNowPlaying);
  AgentContextRegistry.instance.isMediaPlayingProvider =
      () => AudioService.instance.isPlaying;
  registerTogetherStageLaunchers(rootNavigatorKey);
  unawaited(CommunitySupportLinks.hydrateLocalCache().then((_) => TvEditionProfile.enableStartupCloudMetaSync ? CommunitySupportLinks.syncFromCloud() : null));
  unawaited(SponsorConfigService.instance.hydrateLocalCache().then((_) => TvEditionProfile.enableStartupCloudMetaSync ? SponsorConfigService.instance.syncFromCloud() : null));
  runApp(const DeepCloudMobileApp());
  startupTrace.mark(StartupMetricStage.appRun);
  WidgetsBinding.instance.addPostFrameCallback((_) {
    startupTrace.mark(StartupMetricStage.firstFrame);
  });
  unawaited(_bootstrapApplication());
}

bool _backgroundServicesStarted = false;

Future<void> _bootstrapApplication() async {
  final coordinator = AppStartupCoordinator.instance;
  await coordinator.initialize(_initializeStartupCriticalServices);
  if (!coordinator.isReady || _backgroundServicesStarted) return;
  _backgroundServicesStarted = true;
  _initServicesAsync();
}

Future<void> _initializeStartupCriticalServices() async {
  try {
    final supportDir = await AppDirectoryResolver.resolveSupportDirectory();
    final filesDir =
        Directory(p.join(supportDir.path, 'deepcloud_hiker_files'));
    final cookieDir = Directory(p.join(supportDir.path, 'deepcloud_cookies'));
    filesDir.createSync(recursive: true);
    cookieDir.createSync(recursive: true);
    EngineFileSystemBridge.setPersistentRootDirectory(filesDir.path);
    HybridCookieBridge.persistentCookieDirectory = cookieDir.path;
    CloudAuthVaultStore.instance.setPersistentDirectory(supportDir.path);
    try {
      await ErrorLogService.instance.init(baseDirOverride: supportDir);
      ErrorLogService.instance.installDebugPrintHook();
    } catch (e) {
      debugPrint('Error log initialization ignored: $e');
    }
    if (TvEditionProfile.enablePythonPrewarm) await PythonRuntimeLoader.ensureChaquopyVirtualStubs(baseFilesDir: filesDir.path);
  } catch (e) {
    debugPrint('Persistent sandbox directory init ignored: $e');
  }

  final trace = StartupPerformanceTrace.instance;
  await AppDatabase.instance.database;
  trace.mark(StartupMetricStage.databaseReady);
  await AppSettings.instance.init();
  trace.mark(StartupMetricStage.settingsReady);
  await CloudAuthService.instance.hydrateLocalSession();
  trace.mark(StartupMetricStage.sessionReady);
}

void _initServicesAsync() async {
  // 0. 优先初始化设备物理形态与 TV 专版判定，确保后续所有后台模块按正确画像启停
  try {
    await DeviceProfile.init();
  } catch (e, stack) {
    debugPrint('DeviceProfile.init failed: $e\n$stack');
  }

  // 非首屏服务在本地数据库和会话就绪后预热，不阻塞首帧。
  try {
    await CapabilityBaseRegistry.instance.ensureLoaded();
    await DataBootstrapCoordinator.instance.ensureLoaded();
  } catch (e, stack) {
    debugPrint('CapabilityBaseRegistry initialization failed: $e\n$stack');
  }
  try {
    await ImageEnhancementService.loadConfig();
    LocalMediaProxyService.instance.start();
    SourceEnhancementBridges.attachAll();
    await RulePageCacheLifecycle.purgeOnAppStart();
  } catch (e, stack) {
    debugPrint('Optional local service initialization failed: $e\n$stack');
  }

  // 外观配置监听器装配
  try {
    await AppearanceConfigService.instance.init();
    AppearanceConfigService.instance.addListener(SystemUiStyleHelper.restoreFromPlatformBrightness);
    OsThemeBridge.instance.attach(AppearanceConfigService.instance);
    OsDeviceControlsBridge.instance.mediaVolumeSetter = AudioService.instance.setMasterVolume;
    unawaited(OsDeviceControlsBridge.instance.refreshState());
  } catch (e, stack) {
    debugPrint('AppearanceConfigService.init failed: $e\n$stack');
  }
  try {
    await DslAppRepository.syncContributions();
  } catch (e) {
    debugPrint('DslAppRepository.syncContributions ignored: $e');
  }
  if (TvEditionProfile.enableAgentMcpServer) {
    try {
      await AgentServerLifecycle.instance.attach(isMediaPlaying: () => AudioService.instance.isPlaying || AgentMediaBridge.activeVideoMediaHandler != null);
      await AppCommandBus.instance.markSystemReady();
      await NativeAgentBridge.instance.notifyDartReady(navigatorKey: rootNavigatorKey);
      if (TvEditionProfile.enableDynamicShortcuts) NativeAgentBridge.instance.syncDynamicShortcuts();
    } catch (e) { debugPrint('AgentServerLifecycle init ignored: $e'); }
  } else {
    unawaited(AppCommandBus.instance.markSystemReady());
    OsFileOpenCoordinator.instance.markUiReady(rootNavigatorKey);
  }

  // 2. 先初始化云端通行证与安全凭据，确保 SyncManager 启动时即可识别已登录态并自动拉取云端 WebDAV
  try {
    await CloudAuthService.instance.init();
  } catch (e, stack) {
    debugPrint('CloudAuthService.init failed: $e\n$stack');
  }

  // 3. 初始化全端同步管理器与局域网播放接力监听
  LanSyncService.instance.lanRpcPortProvider = () =>
      NeutralLanRpcBridge.isServerRunning
          ? NeutralLanRpcBridge.serverPort
          : null;
  NeutralLanRpcBridge.capabilityPromptHandler = (_, __, ___) async => true;
  LanRpcHostHelper.pairingPromptHandler = (client, ip) =>
      showLanPairingConfirmDialog(rootNavigatorKey.currentContext,
          clientName: client, clientIp: ip);
  LanSyncService.instance.onHandoffReceived = (payload) {
    final target =
        payload.videoUrl.isNotEmpty ? payload.videoUrl : payload.sourceUrl;
    if (target.isEmpty) return;
    rootNavigatorKey.currentState?.pushNamed('/player', arguments: {
      'videoUrl': target,
      if (payload.sourceUrl.isNotEmpty) 'sourceUrl': payload.sourceUrl,
      'title': payload.title,
      if (payload.seriesTitle.isNotEmpty) 'seriesTitle': payload.seriesTitle,
      if (payload.ruleTitle.isNotEmpty) 'ruleTitle': payload.ruleTitle,
      if (payload.detailUrl.isNotEmpty) 'detailUrl': payload.detailUrl,
      if (payload.episodes.isNotEmpty) 'episodes': payload.episodes,
      'initialEpisodeIndex': payload.episodeIndex,
      if (payload.positionSeconds > 3)
        'initialPosition': Duration(seconds: payload.positionSeconds),
    });
  };
  try {
    await SyncManager.instance.init();
  } catch (e, stack) {
    debugPrint('SyncManager.init failed: $e\n$stack');
  }
  if (TvEditionProfile.enableAutoLanSyncServer && !LanSyncService.instance.isRunning) unawaited(LanSyncService.instance.startServer());
  if (TvEditionProfile.enablePythonPrewarm) {
    try {
      final filesDir = p.join((await AppDirectoryResolver.resolveSupportDirectory()).path, 'deepcloud_hiker_files');
      await PythonRuntimeLoader.getRuntimePath(); await PythonRuntimeLoader.ensureChaquopyVirtualStubs(baseFilesDir: filesDir);
    } catch (e) { debugPrint('PythonRuntimeLoader prewarm error: $e'); }
  }
  if (TvEditionProfile.isTvRuntime) {
    try {
      DlnaDmrService.instance.start(
        friendlyName: '墨海云笈 客厅电视',
        onPlay: (videoUrl, title) {
          rootNavigatorKey.currentState?.pushNamed('/player', arguments: {
            'videoUrl': videoUrl,
            'title': title,
          });
        },
      );
    } catch (e, stack) {
      debugPrint('DlnaDmrService.start failed: $e\n$stack');
    }
  }
  WarmPlayerSlot.instance
      .scheduleWarmUp(delay: const Duration(milliseconds: 800));
}

/// 全局滚动行为：桌面端 (Windows/macOS/Linux) 与 Web 端全面激活鼠标左键平滑拖拽滚动 (Drag-to-Scroll)
class AppScrollBehavior extends MaterialScrollBehavior {
  const AppScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
      };
}

class DeepCloudMobileApp extends StatelessWidget {
  const DeepCloudMobileApp({super.key});

  @override
  Widget build(BuildContext context) {
    final appearance = AppearanceConfigService.instance;
    return AnimatedBuilder(
      animation: appearance,
      builder: (context, _) {
        final accent = appearance.accentColor;
        final hasWallpaper = appearance.hasCustomBackground;
        final styleProfile = DeviceStyleProfileResolver.ofContext(context);
        return MaterialApp(
          navigatorKey: rootNavigatorKey,
          navigatorObservers: [SafeNavigator.observer],
          title: '墨海云笈',
          debugShowCheckedModeBanner: false,
          scrollBehavior: const AppScrollBehavior(),
          themeMode: appearance.themeMode,
          theme: AppTheme.buildLightTheme(
            accent, appearance.liquidGlassEnabled, hasWallpaper, null,
            styleProfile, appearance.surfaceMode, appearance.surfaceOpacity, appearance.density, appearance.controlStyle, appearance.wallpaperDim, appearance.skinId, appearance.effectiveEffectType, appearance.activeToneFor(Brightness.light),
          ),
          darkTheme: AppTheme.buildDarkTheme(
            accent, appearance.liquidGlassEnabled, hasWallpaper, null,
            styleProfile, appearance.surfaceMode, appearance.surfaceOpacity, appearance.density, appearance.controlStyle, appearance.wallpaperDim, appearance.skinId, appearance.effectiveEffectType, appearance.activeToneFor(Brightness.dark),
          ),
          initialRoute: '/',
          builder: (context, child) {
            final overlay = SystemUiStyleHelper.overlayStyle(Theme.of(context).brightness, statusBarMode: appearance.statusBarMode);
            return AppTheme.wrapWithShadTheme(
              context,
              AnnotatedRegion<SystemUiOverlayStyle>(
              value: overlay,
              child: TvRemoteInputHost(
                child: DeviceSimulatorWrapper(
                  child: AppStartupGate(
                    coordinator: AppStartupCoordinator.instance,
                    onRetry: AppStartupCoordinator.instance.retry,
                    child: UserAgreementGate(
                      child: CloudLoginGate(
                        child: PostUpdateChangelogGate(
                          navigatorKey: rootNavigatorKey,
                          child: OsScreenDimmerOverlay(
                            child: FloatingOverlayFocusHost(
                              navigatorChild: AppWallpaperBackdrop(child: child ?? const SizedBox.shrink()),
                              overlays: [
                                if (TvEditionProfile.enableFloatingPip) GlobalVideoPipOverlay(navigatorKey: rootNavigatorKey),
                                GlobalFloatingAudioOverlay(navigatorKey: rootNavigatorKey)
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            );
          },
          onGenerateRoute: (settings) {
            if (settings.name == '/') {
              return MaterialPageRoute(
                settings: settings,
                builder: (_) => AppStartupHomeRoute(
                  coordinator: AppStartupCoordinator.instance,
                  homeBuilder: () => const HomePage(),
                ),
              );
            }
            if (settings.name == '/detail') {
              final args = settings.arguments as Map<String, dynamic>;
              final rawProgress = args['initialProgress'];
              final initialProgress =
                  rawProgress is num ? rawProgress.toInt() : null;
              final fallbackEps = (args['fallbackEpisodes'] as List?)?.map((e) {
                if (e is Map) {
                  return e.map(
                      (k, v) => MapEntry(k.toString(), v?.toString() ?? ''));
                }
                return <String, String>{};
              }).toList();
              return MaterialPageRoute(
                settings: settings,
                builder: (_) => DetailPage(
                  rule: args['rule'] as HikerRule,
                  item: args['item'] as RuleItem,
                  targetUrl: args['targetUrl'] as String,
                  inlineRule: args['inlineRule']?.toString(),
                  autoPlayEpisodeTitle: args['autoPlayEpisodeTitle'] as String?,
                  initialProgress: initialProgress,
                  fallbackEpisodes: fallbackEps,
                  fallbackEpisodeIndex:
                      (args['fallbackEpisodeIndex'] as int?) ?? 0,
                  fallbackVideoUrl: args['fallbackVideoUrl']?.toString(),
                ),
              );
            }

            if (settings.name == '/player') {
              final args = (settings.arguments as Map<String, dynamic>?) ?? {};
              Duration? initPos;
              if (args['initialPosition'] is Duration) {
                initPos = args['initialPosition'] as Duration;
              } else if (args['initialPosition'] is int) {
                initPos = Duration(seconds: args['initialPosition'] as int);
              }
              final restoredSession =
                  args['restoredSession'] as VideoPipSession?;
              final rawDetailExtra = args['detailExtra'];
              Widget buildPlayerPage(BuildContext _) => PlayerPage(
                    videoUrl: (args['videoUrl'] as String?) ?? '',
                    sourceUrl: args['sourceUrl']?.toString(),
                    title: (args['title'] as String?) ?? '播放',
                    seriesTitle: args['seriesTitle']?.toString(),
                    ruleTitle: args['ruleTitle']?.toString(),
                    detailUrl: args['detailUrl']?.toString(),
                    detailInlineRule: args['detailInlineRule']?.toString(),
                    detailExtra: rawDetailExtra is Map
                        ? Map<String, dynamic>.from(rawDetailExtra)
                        : null,
                    episodes: (args['episodes'] as List?)?.map((e) {
                      if (e is Map) {
                        return e.map((k, v) =>
                            MapEntry(k.toString(), v?.toString() ?? ''));
                      }
                      return <String, String>{};
                    }).toList(),
                    initialEpisodeIndex:
                        (args['initialEpisodeIndex'] as int?) ?? 0,
                    initialPosition: initPos,
                    restoredSession: restoredSession,
                    initialFullscreen: args['initialFullscreen'] == true,
                    returnSessionOnPop: args['returnSessionOnPop'] == true,
                  );
              if (restoredSession != null) {
                return PageRouteBuilder(
                  settings: settings,
                  transitionDuration: const Duration(milliseconds: 160),
                  reverseTransitionDuration: const Duration(milliseconds: 160),
                  pageBuilder: (ctx, _, __) => buildPlayerPage(ctx),
                  transitionsBuilder: (_, animation, __, child) =>
                      FadeTransition(opacity: animation, child: child),
                );
              }
              return MaterialPageRoute(settings: settings, builder: buildPlayerPage);
            }

            if (settings.name == '/search') {
              final args = settings.arguments as Map<String, dynamic>?;
              return MaterialPageRoute(
                settings: settings,
                builder: (_) => SearchPage(
                  rule: args?['rule'] as HikerRule?,
                  initialKeyword: args?['initialKeyword'] as String?,
                ),
              );
            }

            if (settings.name == '/rules_manager') {
              return MaterialPageRoute(
                  settings: settings,
                  builder: (_) => const RulesManagerPage());
            }

            if (settings.name == '/widget_hub') {
              return MaterialPageRoute(
                  settings: settings,
                  builder: (_) => const WidgetRepoHubPage());
            }

            if (settings.name == '/rule_editor') {
              final args = settings.arguments as Map<String, dynamic>?;
              final targetRule = args?['createNew'] == true
                  ? null
                  : (args?['rule'] as HikerRule?);
              if (targetRule != null && targetRule.isDeepApp) {
                return MaterialPageRoute(
                  settings: settings,
                  builder: (_) => DeepAppStudioRedirectPage(rule: targetRule),
                );
              }
              return MaterialPageRoute(
                settings: settings,
                builder: (_) => HikerRuleEditorPage(initialRule: targetRule),
              );
            }

            if (settings.name == '/dsl_preview') {
              return MaterialPageRoute(
                  settings: settings,
                  builder: (_) => const DslSandboxPreviewPage());
            }

            if (settings.name == '/hiker_draft_preview') {
              return MaterialPageRoute(
                  settings: settings,
                  builder: (_) => const HikerDraftPreviewPage());
            }

            if (settings.name == '/market') return MaterialPageRoute(settings: settings, builder: (_) => const MarketPage());
            if (settings.name == '/sync') return MaterialPageRoute(settings: settings, builder: (_) => const SyncPage());
            if (settings.name == '/favorites_history') return MaterialPageRoute(settings: settings, builder: (_) => const FavoritesHistoryPage());
            if (settings.name == '/downloads') return MaterialPageRoute(settings: settings, builder: (_) => const DownloadsPage());

            if (settings.name == '/novel_reader') {
              final args = settings.arguments as Map<String, dynamic>;
              return MaterialPageRoute(
                settings: settings,
                builder: (_) => NovelReaderPage(
                  bookTitle: args['bookTitle'] as String? ?? '小说阅读',
                  chapterTitle: args['chapterTitle'] as String? ?? '',
                  initialContent: args['content'] as String? ?? '',
                  chapters: (args['chapters'] as List<dynamic>?)
                          ?.map((e) => Map<String, dynamic>.from(e as Map))
                          .toList() ??
                      const [],
                  initialChapterIndex: args['initialIndex'] as int? ?? 0,
                  rule: args['rule'] as HikerRule?,
                  detailUrl: args['detailUrl'] as String?,
                ),
              );
            }
            if (settings.name == '/comic_reader') {
              final args = settings.arguments as Map<String, dynamic>;
              return MaterialPageRoute(
                settings: settings,
                builder: (_) => ComicReaderPage(
                  comicTitle: args['comicTitle'] as String? ?? '漫画阅览',
                  episodeTitle: args['episodeTitle'] as String? ?? '',
                  images: (args['images'] as List<dynamic>?)
                          ?.map((e) => e.toString())
                          .toList() ??
                      const [],
                  episodes: (args['episodes'] as List<dynamic>?)
                          ?.map((e) => Map<String, dynamic>.from(e as Map))
                          .toList() ??
                      const [],
                  initialEpisodeIndex: args['initialIndex'] as int? ?? 0,
                  rule: args['rule'] as HikerRule?,
                  detailUrl: args['detailUrl'] as String?,
                ),
              );
            }

            if (settings.name == '/audio_stage') {
              return MaterialPageRoute(
                settings: settings,
                builder: (_) => const AudioStagePage(),
                fullscreenDialog: true,
              );
            }

            return null;
          },
        );
      },
    );
  }
}
