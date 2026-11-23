import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../router/hiker_action.dart';
import '../router/hiker_action_parser.dart';
import 'hiker_isolate_runner.dart';

/// A reader owns the rule session for its current chapter.
class HikerReaderChapterLoader {
  HikerIsolateRunner? _runner;

  Future<List<RuleItem>> load({
    required HikerRule rule,
    required String url,
    required String title,
    String? detailUrl,
    Map<String, dynamic> extra = const {},
  }) async {
    dispose();
    final inline = HikerActionParser.parseRuleAction(url);
    final action =
        inline == null ? HikerActionParser.parseScriptAction(url) : null;
    final rawTarget = inline?.targetUrl ?? action?.baseUrl ?? url;
    final nav = HikerActionParser.parseNavigation(rawTarget);
    final target = switch (nav.kind) {
      HikerNavKind.novel || HikerNavKind.comic => nav.url,
      _ => rawTarget,
    };
    final input = target == 'hiker://empty' ? '' : target;
    String pageUrl;
    if (action != null && action.baseUrl.isNotEmpty && action.baseUrl.startsWith('http')) {
      pageUrl = action.baseUrl;
      if (pageUrl.contains('#') && !pageUrl.contains('#/')) {
        pageUrl = pageUrl.split('#')[0].trim();
      }
    } else {
      pageUrl = (action != null || target.isEmpty) ? (detailUrl ?? rule.url) : target;
    }
    final runner = _runner = HikerIsolateRunner(rule: rule);
    try {
      await runner.initSandbox(
        currentUrl: pageUrl,
        input: input,
        initialPageParams: HikerActionDispatcher.extractPageParams(
          RuleItem(title: title, extra: extra),
          target,
          HikerActionDispatcher.extractPageParams(null, detailUrl),
        ),
        myType: 'detail',
      );
      if (action != null) {
        return await runner.executeCode('js:${action.executionCode}',
            fromAction: true);
      }
      var code = inline?.inlineRule ?? '';
      if (code.isEmpty && target.startsWith('hiker://page/')) {
        final path = Uri.tryParse(target)?.pathSegments.join('/') ?? '';
        code = await runner.getSubPageRule(path) ?? '';
      }
      if (code.isEmpty) code = rule.detailFindRule ?? '';
      return await runner.executeCode(
        code.isEmpty ? r"$.require('auto').autoPage(MY_URL, 'detail')" : code,
      );
    } finally {
      if (identical(_runner, runner)) _runner = null;
      runner.dispose();
    }
  }

  void dispose() {
    _runner?.dispose();
    _runner = null;
  }
}
