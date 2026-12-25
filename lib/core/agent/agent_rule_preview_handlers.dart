import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import '../../domain/models/rule.dart';
import '../browser/service/headless_webview_fetcher.dart';
import '../network/http_client.dart';
import '../rules/hiker_draft_hot_reload_bus.dart';
import '../rules/hiker_rule_draft_runner.dart';
import '../rules/hiker_rule_validator.dart';
import 'agent_dom_inspector.dart';
import 'agent_models.dart';
import '../rules/authoring/authoring_preview.dart';
import '../rules/authoring/rule_editable.dart';
import 'agent_query_handlers.dart';

/// 面向海阔规则的 MCP 目标页面探测与草稿热推处理器
class AgentRulePreviewHandlers {
  final AgentDataSource dataSource;
  final HikerDraftHotReloadBus? hotReloadBus;
  final Future<void> Function(String url, String reason)? onManualVerificationFallback;

  const AgentRulePreviewHandlers({
    required this.dataSource,
    this.hotReloadBus,
    this.onManualVerificationFallback,
  });

  Future<AgentResult> inspectTargetPage(Map<String, dynamic> args) async {
    final rawUrl = args['url']?.toString().trim() ?? '';
    final uri = Uri.tryParse(rawUrl);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) {
      return AgentResult.error(AgentErrorCode.invalidArgs, '请提供合法的 http 或 https URL');
    }

    final mode = (args['mode']?.toString().trim().toLowerCase() == 'webview') ? 'webview' : 'http';
    final selector = args['selector']?.toString();
    final maxLength = _parseBoundedInt(
      args['maxLength'],
      fallback: AgentDomInspector.defaultMaxLength,
      min: AgentDomInspector.minMaxLength,
      max: AgentDomInspector.maxAllowedLength,
    );

    final headers = <String, String>{};
    if (args['headers'] is Map) {
      (args['headers'] as Map).forEach((k, v) {
        if (k != null && v != null) headers[k.toString()] = v.toString();
      });
    }

    try {
      final fetched = await (dataSource.inspectTargetPage ?? _defaultFetchPage)(
        url: rawUrl,
        mode: mode,
        headers: headers,
      );

      final result = AgentDomInspector.inspectHtml(
        html: fetched.html,
        url: fetched.finalUrl,
        statusCode: fetched.statusCode,
        selector: selector,
        maxLength: maxLength,
      );

      final manualHandler = dataSource.onManualVerificationNeeded ?? onManualVerificationFallback;
      if (result.needsManualAction && manualHandler != null) {
        await manualHandler(
          result.url,
          result.manualActionReason ?? '需用户在可见网页中完成验证',
        );
      }

      return AgentResult.ok(data: {
        'mode': mode,
        ...result.toJson(),
      });
    } catch (e) {
      return AgentResult.error(AgentErrorCode.executionFailed, '目标页面抓取失败: $e');
    }
  }

  Future<AgentResult> previewRuleDraft(Map<String, dynamic> args) async {
    Map<String, dynamic>? rawMap = _decodeMap(args['rule']);
    late final HikerRule targetRule;

    if (rawMap != null) {
      final validation = HikerRuleValidator.validateMap(rawMap);
      if (!validation.valid) {
        return AgentResult.error(
          AgentErrorCode.invalidArgs,
          '扩展规则草稿校验未通过: ${validation.errors.first.message}',
          data: validation.toJson(),
        );
      }
      targetRule = RuleEditable.normalize(rawMap);
    } else {
      final id = args['id']?.toString().trim() ?? '';
      final title = args['title']?.toString().trim() ?? '';
      if (id.isEmpty && title.isEmpty) {
        return AgentResult.error(AgentErrorCode.invalidArgs, '请提供规则 rule JSON 或指定 title / id');
      }
      final rules = await dataSource.loadRules();
      HikerRule? found;
      if (id.isNotEmpty) {
        found = rules.cast<HikerRule?>().firstWhere((r) => r?.id == id, orElse: () => null);
      }
      if (found == null && title.isNotEmpty) {
        found = rules.cast<HikerRule?>().firstWhere((r) => r?.title == title, orElse: () => null);
      }
      if (found == null) {
        return AgentResult.error(AgentErrorCode.notFound, '未找到可预览的规则');
      }
      targetRule = found;
    }

    final entry = HikerRuleDraftRunner.parseEntry(args['entry']?.toString());
    final pagePath = args['pagePath']?.toString();
    final targetUrl = args['targetUrl']?.toString();
    final keyword = args['keyword']?.toString() ?? '';
    final page = _parseBoundedInt(args['page'], fallback: 1, min: 1, max: 999);

    final bus = hotReloadBus ?? HikerDraftHotReloadBus.instance;
    final receipt = AuthoringPreview.instance.publish(
        channel: 'hiker',
        rule: RuleEditable.project(targetRule),
        requestId: args['requestId']?.toString(),
        revision: bus.revision + 1,
        hasConsumer: bus.isPreviewPageActive);
    if (!receipt.fresh) return AgentResult.ok(data: receipt.report);
    final revision = bus.publishDraft(
      rule: targetRule,
      authoringRunId: receipt.run.runId,
      entry: entry,
      pagePath: pagePath,
      targetUrl: targetUrl,
      keyword: keyword,
      page: page,
    );

    return AgentResult.ok(data: {
      ...receipt.report,
      'ackPoll': {
        'tool': 'get_rule_debug_logs',
        'args': {'runId': receipt.run.runId},
      },
      'previewing': true,
      'persisted': false,
      'revision': revision,
      'title': targetRule.title,
      'colType': targetRule.colType,
      'entry': entry.name,
    });
  }

  static Future<({int statusCode, String finalUrl, String html})> _defaultFetchPage({
    required String url,
    required String mode,
    Map<String, String> headers = const {},
  }) async {
    if (mode == 'webview') {
      final cancelCompleter = Completer<void>();
      final timer = Timer(const Duration(seconds: 16), () {
        if (!cancelCompleter.isCompleted) cancelCompleter.complete();
      });
      try {
        final fetched = await HeadlessWebViewFetcher.fetchCodeByWebView(
          url,
          {
            'timeout': 15000,
            if (headers.isNotEmpty) 'headers': headers,
          },
          cancelled: cancelCompleter.future,
        );
        return (
          statusCode: fetched.html.isEmpty ? 504 : 200,
          finalUrl: fetched.url.isEmpty ? url : fetched.url,
          html: fetched.html,
        );
      } finally {
        timer.cancel();
        if (!cancelCompleter.isCompleted) cancelCompleter.complete();
      }
    }

    final res = await AppHttpClient.instance.dio.get<String>(
      url,
      options: Options(
        headers: headers.isEmpty ? null : headers,
        responseType: ResponseType.plain,
        validateStatus: (status) => status != null && status < 600,
        receiveTimeout: const Duration(seconds: 15),
      ),
    );
    return (
      statusCode: res.statusCode ?? 200,
      finalUrl: res.realUri.toString(),
      html: res.data ?? '',
    );
  }

  static Map<String, dynamic>? _decodeMap(dynamic raw) {
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is String && raw.trim().startsWith('{')) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    return null;
  }

  static int _parseBoundedInt(dynamic raw, {required int fallback, required int min, required int max}) {
    final val = raw is int ? raw : int.tryParse(raw?.toString() ?? '');
    if (val == null) return fallback;
    return val.clamp(min, max);
  }
}
