import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/agent/agent_context_registry.dart';
import 'package:deepcloud_mobile/core/agent/agent_query_handlers.dart';
import 'package:deepcloud_mobile/core/agent/agent_server_lifecycle.dart';
import 'package:deepcloud_mobile/core/agent/app_command_bus.dart';
import 'package:deepcloud_mobile/core/agent/local_agent_mcp_server.dart';
import 'package:deepcloud_mobile/core/agent/pending_action_queue.dart';
import 'package:deepcloud_mobile/core/config/app_settings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AgentServerLifecycle', () {
    late LocalAgentMcpServer server;
    late AgentServerLifecycle lifecycle;
    late List<String> keepaliveEvents;
    var isPlaying = false;

    setUp(() async {
      isPlaying = false;
      keepaliveEvents = <String>[];
      AppSettings.debugVarWriterOverride = (_, __) async {};
      await AppSettings.instance.setEnableAgentMcpServer(true);
      await AppSettings.instance.setEnableLanAgentBridge(false);
      await AppSettings.instance.setEnableHiker52020Server(false);
      await AppSettings.instance.setEnableAgentMcpBackgroundKeepAlive(false);
      final bus = AppCommandBus(
        registry: AgentContextRegistry.forTesting(),
        queue: PendingActionQueue.forTesting(),
        dataSource: AgentDataSource(
          loadRules: () async => const [],
          loadHistory: ({int limit = 50}) async => const [],
          loadFavorites: () async => const [],
          executeHeadlessSearch: ({required rules, required keyword, required limit}) async => const [],
        ),
      );
      server = LocalAgentMcpServer(bus: bus);
      lifecycle = AgentServerLifecycle(
        server: server,
        settings: AppSettings.instance,
        isMediaPlayingProvider: () => isPlaying,
        startKeepalive: (port, {required owner}) async {
          keepaliveEvents.add('start:$owner');
          return true;
        },
        stopKeepalive: ({required owner}) async {
          keepaliveEvents.add('stop:$owner');
        },
      );
    });

    tearDown(() async {
      await lifecycle.detach();
      await server.stop();
      AppSettings.debugVarWriterOverride = null;
    });

    test('starts on foreground, stops on idle background, and stays alive while playing media', () async {
      await lifecycle.handleLifecycleState(AppLifecycleState.resumed);
      expect(server.isRunning, isTrue);

      // 无媒体播放且未开启后台保活时，退回后台应关闭端口
      await lifecycle.handleLifecycleState(AppLifecycleState.paused);
      expect(server.isRunning, isFalse);

      // 有后台听书/媒体播放时，退回后台仍保活
      isPlaying = true;
      await lifecycle.handleLifecycleState(AppLifecycleState.resumed);
      expect(server.isRunning, isTrue);
      await lifecycle.handleLifecycleState(AppLifecycleState.paused);
      expect(server.isRunning, isTrue);

      // 停止播放后立即释放端口
      isPlaying = false;
      await lifecycle.notifyMediaActivityChanged();
      expect(server.isRunning, isFalse);
    });

    test('keeps MCP server and foreground keep-alive owner running in background when enabled', () async {
      await AppSettings.instance.setEnableAgentMcpBackgroundKeepAlive(true);
      await lifecycle.handleLifecycleState(AppLifecycleState.resumed);
      expect(server.isRunning, isTrue);
      expect(lifecycle.isKeepaliveActive, isTrue);
      expect(keepaliveEvents, contains('start:mcp'));

      // 无媒体播放退至后台仍保持端口在线与保活 owner 活跃
      await lifecycle.handleLifecycleState(AppLifecycleState.paused);
      expect(server.isRunning, isTrue);
      expect(lifecycle.isKeepaliveActive, isTrue);

      await lifecycle.handleLifecycleState(AppLifecycleState.hidden);
      expect(server.isRunning, isTrue);

      // 关闭后台保活后退后台立即停服并释放 mcp owner
      await AppSettings.instance.setEnableAgentMcpBackgroundKeepAlive(false);
      await lifecycle.syncServerState();
      expect(server.isRunning, isFalse);
      expect(lifecycle.isKeepaliveActive, isFalse);
      expect(keepaliveEvents, contains('stop:mcp'));
    });

    test('manages optional 52020 keep-alive owner independently and stops on master off', () async {
      await AppSettings.instance.setEnableAgentMcpBackgroundKeepAlive(true);
      await AppSettings.instance.setEnableHiker52020Server(true);
      await lifecycle.handleLifecycleState(AppLifecycleState.paused);
      expect(server.isRunning, isTrue);
      expect(lifecycle.legacy52020Server.isRunning, isTrue);
      expect(keepaliveEvents, contains('start:mcp'));
      expect(keepaliveEvents, contains('start:hiker_52020'));

      // 仅关闭 52020 时只释放 hiker_52020 owner，不误停 mcp
      keepaliveEvents.clear();
      await AppSettings.instance.setEnableHiker52020Server(false);
      await lifecycle.syncServerState();
      expect(server.isRunning, isTrue);
      expect(lifecycle.legacy52020Server.isRunning, isFalse);
      expect(keepaliveEvents, contains('stop:hiker_52020'));
      expect(keepaliveEvents, isNot(contains('stop:mcp')));

      // 关闭总开关后全部停服并释放剩余 owner
      await AppSettings.instance.setEnableAgentMcpServer(false);
      await lifecycle.syncServerState();
      expect(server.isRunning, isFalse);
      expect(lifecycle.isKeepaliveActive, isFalse);
      expect(keepaliveEvents, contains('stop:mcp'));
    });

    test('recovers automatically after unexpected server close while active', () async {
      await AppSettings.instance.setEnableAgentMcpBackgroundKeepAlive(true);
      await lifecycle.attach();
      expect(server.isRunning, isTrue);

      server.onUnexpectedClose?.call();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(server.isRunning, isTrue);
    });

    test('completely disables MCP server when master toggle is turned off', () async {
      await AppSettings.instance.setEnableAgentMcpServer(true);
      await lifecycle.handleLifecycleState(AppLifecycleState.resumed);
      expect(server.isRunning, isTrue);

      // 关闭总开关后立即停服，且即使在前台或播放媒体期间也不再拉起
      await AppSettings.instance.setEnableAgentMcpServer(false);
      await lifecycle.syncServerState();
      expect(server.isRunning, isFalse);

      isPlaying = true;
      await lifecycle.handleLifecycleState(AppLifecycleState.resumed);
      await lifecycle.notifyMediaActivityChanged();
      expect(server.isRunning, isFalse);

      // 重新开启后恢复正常启动
      await AppSettings.instance.setEnableAgentMcpServer(true);
      await lifecycle.syncServerState();
      expect(server.isRunning, isTrue);
    });
  });
}
