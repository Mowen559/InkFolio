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
  group('AgentServerLifecycle', () {
    late LocalAgentMcpServer server;
    late AgentServerLifecycle lifecycle;
    var isPlaying = false;

    setUp(() {
      isPlaying = false;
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
      );
    });

    tearDown(() async {
      await server.stop();
    });

    test('starts on foreground, stops on idle background, and stays alive while playing media', () async {
      await lifecycle.handleLifecycleState(AppLifecycleState.resumed);
      expect(server.isRunning, isTrue);

      // 无媒体播放时退回后台应关闭端口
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
