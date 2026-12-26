import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import '../database/app_database.dart';
import '../market/os_file_open_coordinator.dart';
import 'agent_models.dart';
import 'app_command_bus.dart';

/// 跨平台原生助手信道桥接 (DeepLink / Shortcuts / AppFunctions / AppIntents / MediaSession)
class NativeAgentBridge {
  static const MethodChannel channel = MethodChannel('deepcloud/agent');
  static final NativeAgentBridge instance = NativeAgentBridge(
    bus: AppCommandBus.instance,
  );

  final AppCommandBus bus;
  bool _initialized = false;
  Future<void> Function(String command, Map<String, dynamic> args)? onMediaCommand;

  NativeAgentBridge({required this.bus});

  /// 初始化 MethodChannel 监听，接收来自 Android/iOS 原生层的异步指令
  void init() {
    if (_initialized) return;
    _initialized = true;
    channel.setMethodCallHandler(handleNativeMethodCall);
  }

  /// 处理来自原生层的 MethodChannel 调用（开放给单元测试直调验证）
  Future<dynamic> handleNativeMethodCall(MethodCall call) async {
    switch (call.method) {
      case 'onDeepLink':
        final rawUri = call.arguments?.toString() ?? '';
        final inv = parseDeepLinkUri(Uri.tryParse(rawUri));
        if (inv == null) {
          return AgentResult.error(AgentErrorCode.invalidArgs, '无效的深度链接: $rawUri').toJson();
        }
        final res = await bus.dispatch(inv);
        return res.toJson();

      case 'onAgentCall':
        final map = call.arguments is Map
            ? Map<String, dynamic>.from(call.arguments as Map)
            : <String, dynamic>{};
        final inv = AgentInvocation.fromJson({
          ...map,
          'channelMode': map['channelMode'] ?? 'interactive',
        });
        final res = await bus.dispatch(inv);
        return res.toJson();

      case 'onOpenFile':
        final filePath = call.arguments?.toString() ?? '';
        OsFileOpenCoordinator.instance.enqueueFilePath(filePath);
        return {'status': 'OK'};

      case 'onOpenUrl':
        final url = call.arguments?.toString() ?? '';
        OsFileOpenCoordinator.instance.enqueueIncomingUrl(url);
        return {'status': 'OK'};

      case 'onMediaCommand':
        final map = call.arguments is Map
            ? Map<String, dynamic>.from(call.arguments as Map)
            : <String, dynamic>{};
        final cmd = map['command']?.toString() ?? '';
        await onMediaCommand?.call(cmd, map);
        return {'status': 'OK'};

      default:
        throw MissingPluginException('未实现的方法: ${call.method}');
    }
  }

  /// 将 `deepcloud://agent/<tool>?...` 解析为标准直达动作请求
  static AgentInvocation? parseDeepLinkUri(Uri? uri) {
    if (uri == null || uri.scheme != 'deepcloud' || uri.host != 'agent') {
      return null;
    }
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.isEmpty) return null;

    final rawAction = segments.first.trim();
    final qp = uri.queryParameters;
    switch (rawAction) {
      case 'search':
      case 'open_search':
        return AgentInvocation(
          tool: 'open_search',
          args: {
            'keyword': qp['keyword'] ?? qp['q'] ?? '',
            if (qp['rule'] != null || qp['ruleTitle'] != null)
              'ruleTitle': qp['rule'] ?? qp['ruleTitle'],
          },
          channelMode: AgentChannelMode.direct,
        );
      case 'switch_rule':
      case 'rule':
        return AgentInvocation(
          tool: 'switch_rule',
          args: {'name': qp['name'] ?? qp['title'] ?? ''},
          channelMode: AgentChannelMode.direct,
        );
      case 'scroll':
      case 'scroll_view':
        return AgentInvocation(
          tool: 'scroll_view',
          args: {
            'direction': qp['direction'] ?? 'down',
            if (qp['ratio'] != null) 'ratio': double.tryParse(qp['ratio']!) ?? 0.8,
          },
          channelMode: AgentChannelMode.direct,
        );
      case 'navigate':
      case 'back':
      case 'home':
        return AgentInvocation(
          tool: 'navigate',
          args: {'action': rawAction == 'home' ? 'home' : (qp['action'] ?? 'back')},
          channelMode: AgentChannelMode.direct,
        );
      case 'play_episode':
      case 'episode':
        return AgentInvocation(
          tool: 'play_episode',
          args: {
            'ep': qp['ep'] ?? qp['episode'] ?? 'next',
            if (qp['detailUrl'] != null) 'detailUrl': qp['detailUrl'],
            if (qp['ruleTitle'] != null) 'ruleTitle': qp['ruleTitle'],
          },
          channelMode: AgentChannelMode.direct,
        );
      case 'favorite':
      case 'toggle_favorite':
        return AgentInvocation(
          tool: 'toggle_favorite',
          args: {'mode': qp['mode'] ?? 'toggle'},
          channelMode: AgentChannelMode.direct,
        );
      case 'resume':
      case 'resume_history':
        return AgentInvocation(
          tool: 'resume_history',
          args: {
            if (qp['title'] != null) 'title': qp['title'],
            if (qp['ruleTitle'] != null) 'ruleTitle': qp['ruleTitle'],
          },
          channelMode: AgentChannelMode.direct,
        );
      default:
        return null;
    }
  }

  /// 从本地 SQLite 动态提取 Top 4 快捷入口同步给 Android ShortcutManager / iOS Spotlight
  Future<void> syncDynamicShortcuts() async {
    if (kIsWeb || (!Platform.isAndroid && !Platform.isIOS)) return;
    try {
      final history = await AppDatabase.instance.getHistoryList(limit: 2);
      final rules = await AppDatabase.instance.getAllRules();
      final items = <Map<String, String>>[
        {
          'id': 'agent_search',
          'shortLabel': '聚合搜索',
          'longLabel': '语音聚合搜索影视与小说',
          'uri': 'deepcloud://agent/search?keyword=',
        },
      ];
      if (history.isNotEmpty) {
        final top = history.first;
        final title = (top['series_title']?.toString() ?? '').trim();
        if (title.isNotEmpty) {
          items.add({
            'id': 'agent_resume_latest',
            'shortLabel': '续播 $title',
            'longLabel': '从足迹继续观看 $title',
            'uri': 'deepcloud://agent/resume?title=${Uri.encodeComponent(title)}',
          });
        }
      }
      for (final r in rules.take(4 - items.length)) {
        items.add({
          'id': 'agent_rule_${r.id}',
          'shortLabel': r.title,
          'longLabel': '打开小程序 ${r.title}',
          'uri': 'deepcloud://agent/switch_rule?name=${Uri.encodeComponent(r.title)}',
        });
      }
      await channel.invokeMethod('syncDynamicShortcuts', {'shortcuts': items});
    } catch (e) {
      debugPrint('[NativeAgentBridge] syncDynamicShortcuts ignored: $e');
    }
  }

  /// 同步音视频播放态至系统 MediaSession
  Future<void> updateMediaSession({
    required String title,
    String subtitle = '',
    required bool isPlaying,
    int positionMs = 0,
    int durationMs = 0,
  }) async {
    try {
      await channel.invokeMethod('updateMediaSession', {
        'title': title,
        'subtitle': subtitle,
        'isPlaying': isPlaying,
        'positionMs': positionMs,
        'durationMs': durationMs,
      });
    } catch (_) {}
  }

  /// 通知原生引擎就绪，拉取冷启动积压 DeepLink 与系统打开文件
  Future<void> notifyDartReady({GlobalKey<NavigatorState>? navigatorKey}) async {
    try {
      final initialUri = await channel.invokeMethod<String>('consumePendingDeepLink');
      if (initialUri != null && initialUri.isNotEmpty) {
        final inv = parseDeepLinkUri(Uri.tryParse(initialUri));
        if (inv != null) {
          await bus.dispatch(inv);
        }
      }
    } catch (_) {}
    try {
      final initialFile = await channel.invokeMethod<String>('consumePendingOpenFile');
      if (initialFile != null && initialFile.isNotEmpty) {
        OsFileOpenCoordinator.instance.enqueueFilePath(initialFile);
      }
    } catch (_) {}
    try {
      final initialUrl = await channel.invokeMethod<String>('consumePendingOpenUrl');
      if (initialUrl != null && initialUrl.isNotEmpty) {
        OsFileOpenCoordinator.instance.enqueueIncomingUrl(initialUrl);
      }
    } catch (_) {}
    if (navigatorKey != null) {
      OsFileOpenCoordinator.instance.markUiReady(navigatorKey);
    }
  }

  static void enqueueStartupArgs(List<String> args) =>
      OsFileOpenCoordinator.instance.enqueueLaunchArgs(args);
}
