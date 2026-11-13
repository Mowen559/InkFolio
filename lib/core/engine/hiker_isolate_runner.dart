import 'dart:async';
import 'dart:isolate';
import 'package:flutter/foundation.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../database/app_database.dart';
import 'hiker_ui_actions.dart';
import 'js_engine.dart';

/// 后台 Isolate 规则执行请求参数包 (支持全量跨线程值拷贝传输)
class HikerIsolateTask {
  final Map<String, dynamic> ruleMap;
  final String currentUrl;
  final int page;
  final String keyword;
  final String input;
  final String myCate;
  final int? myIndex;
  final String? initialHtml;
  final Map<String, dynamic>? initialPageParams;
  final String codeToExecute; // 为空时默认执行 rule.findRule
  final Map<String, String> preloadedVars;

  HikerIsolateTask({
    required this.ruleMap,
    required this.currentUrl,
    this.page = 1,
    this.keyword = '',
    this.input = '',
    this.myCate = '',
    this.myIndex,
    this.initialHtml,
    this.initialPageParams,
    this.codeToExecute = '',
    required this.preloadedVars,
  });
}

/// 后台 Isolate 规则执行产物包
class HikerIsolateResult {
  final bool success;
  final List<Map<String, dynamic>> items;
  final List<Map<String, dynamic>> uiActions;
  final String? errorMessage;
  final Map<String, dynamic> updatedPageParams;

  HikerIsolateResult({
    required this.success,
    this.items = const [],
    this.uiActions = const [],
    this.errorMessage,
    this.updatedPageParams = const {},
  });
}

/// 顶级静态入口函数：在独立子线程 Isolate 中启动 QuickJS 沙箱并执行求值
Future<void> _hikerIsolateEntry(List<dynamic> args) async {
  final SendPort sendPort = args[0] as SendPort;
  final HikerIsolateTask task = args[1] as HikerIsolateTask;

  try {
    final rule = HikerRule.fromMap(task.ruleMap);
    final engine = HikerJsEngine(rule: rule);

    final collectedActions = <Map<String, dynamic>>[];
    engine.onUiAction = (action) {
      collectedActions.add(action.toJson());
    };

    // 注入预取变量
    await engine.initSandbox(
      currentUrl: task.currentUrl,
      page: task.page,
      keyword: task.keyword,
      input: task.input,
      myCate: task.myCate,
      myIndex: task.myIndex,
      initialHtml: task.initialHtml,
      initialPageParams: task.initialPageParams,
    );

    List<RuleItem> items = [];
    if (task.codeToExecute.isNotEmpty) {
      items = await engine.executeCode(task.codeToExecute);
    } else {
      items = await engine.executeHome();
    }

    final serializedItems = items.map((it) => it.toJson()).toList();
    final updatedParams = Map<String, dynamic>.from(engine.pageParams);

    engine.dispose();

    final result = HikerIsolateResult(
      success: true,
      items: serializedItems,
      uiActions: collectedActions,
      updatedPageParams: updatedParams,
    );

    sendPort.send(result);
  } catch (e, stack) {
    debugPrint('[HikerIsolateRunner] Worker 异常: $e\n$stack');
    final result = HikerIsolateResult(
      success: false,
      errorMessage: e.toString(),
    );
    sendPort.send(result);
  }
}

/// 规则多线程后台运行中枢 (彻底将 QuickJS 同步阻塞求值移出 Flutter UI 线程)
class HikerIsolateRunner {
  /// 在后台独立 Isolate 线程中安全执行海阔规则，无论底层发生多少次同步 curl 阻塞，UI 线程 100% 保持流畅
  static Future<List<RuleItem>> execute({
    required HikerRule rule,
    required String currentUrl,
    int page = 1,
    String keyword = '',
    String input = '',
    String myCate = '',
    int? myIndex,
    String? initialHtml,
    Map<String, dynamic>? initialPageParams,
    String codeToExecute = '',
    Function(HikerUiAction action)? onUiAction,
    Function(Map<String, dynamic> updatedParams)? onPageParamsUpdated,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    // 1. 在 UI 线程快速预读 SQLite 变量表 (SQLite 无法跨 Isolate 共享 handle)
    Map<String, String> preloadedVars = {};
    try {
      preloadedVars = await AppDatabase.instance.getVarsByPrefix('${rule.title}@');
    } catch (_) {}

    final task = HikerIsolateTask(
      ruleMap: rule.toMap(),
      currentUrl: currentUrl,
      page: page,
      keyword: keyword,
      input: input,
      myCate: myCate,
      myIndex: myIndex,
      initialHtml: initialHtml,
      initialPageParams: initialPageParams,
      codeToExecute: codeToExecute,
      preloadedVars: preloadedVars,
    );

    final receivePort = ReceivePort();
    Isolate? isolate;

    try {
      isolate = await Isolate.spawn(
        _hikerIsolateEntry,
        [receivePort.sendPort, task],
        errorsAreFatal: true,
      );

      final dynamic response = await receivePort.first.timeout(timeout, onTimeout: () {
        throw TimeoutException('后台规则执行超时(${timeout.inSeconds}秒)');
      });

      if (response is HikerIsolateResult) {
        if (!response.success) {
          throw Exception(response.errorMessage ?? '未知沙箱错误');
        }

        // 分发 UI Actions 到主线程
        if (onUiAction != null && response.uiActions.isNotEmpty) {
          for (final rawAction in response.uiActions) {
            final action = HikerUiAction.fromJson(rawAction);
            onUiAction(action);
          }
        }

        // 回传更新后的 pageParams
        if (onPageParamsUpdated != null && response.updatedPageParams.isNotEmpty) {
          onPageParamsUpdated(response.updatedPageParams);
        }

        return response.items.map((json) => RuleItem.fromJson(json)).toList();
      }

      return [];
    } finally {
      receivePort.close();
      isolate?.kill(priority: Isolate.immediate);
    }
  }
}
