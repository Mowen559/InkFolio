import 'dart:convert';

import '../../domain/models/rule.dart';
import '../database/app_database.dart';
import '../engine/hiker_isolate_runner.dart';
import '../router/hiker_action_parser.dart';

/// Resolves an episode for initial playback, queue changes and token refresh.
Future<String?> resolveHikerMediaAction(
  String url, {
  required String? ruleTitle,
  HikerRule? rule,
  String? detailUrl,
  int? position,
  Map<String, dynamic>? pageParams,
}) async {
  final action = HikerActionParser.parseScriptAction(url);
  if (action == null) return url;
  final activeRule = rule ??
      (ruleTitle == null
          ? null
          : await AppDatabase.instance.getRuleByTitle(ruleTitle));
  if (activeRule == null) return null;

  final runner = HikerIsolateRunner(rule: activeRule);
  try {
    final pageUrl = detailUrl ?? activeRule.url;
    await runner.initSandbox(
      currentUrl: pageUrl,
      input: action.baseUrl == 'hiker://empty'
          ? ''
          : action.baseUrl.replaceFirst('#noLoading#', ''),
      myIndex: position,
      initialPageParams: {
        ...?Uri.tryParse(pageUrl)?.queryParameters,
        ...?pageParams,
      },
    );
    final items =
        await runner.executeCode('js:${action.code}', fromAction: true);
    final streams =
        items.where((item) => item.url?.trim().isNotEmpty ?? false).toList();
    if (streams.isEmpty) return null;
    if (streams.length == 1) return streams.single.url;
    return jsonEncode({
      'urls': streams.map((item) => item.url).toList(),
      'names': streams.map((item) => item.title).toList(),
    });
  } finally {
    runner.dispose();
  }
}
