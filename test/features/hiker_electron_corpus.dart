import 'dart:io';

import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/engine/episode_cluster.dart';
import 'package:deepcloud_mobile/core/engine/hiker_isolate_runner.dart';
import 'package:deepcloud_mobile/core/router/hiker_action.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/core/util/hiker_url_resolver.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<List<Map<String, Object?>>> runElectronCorpus(
  String source, {
  required Future<void> Function(Map<String, Object?>) onResult,
  String? filterRule,
  Future<Map<String, Object?>> Function(HikerPlaybackEntry, HikerNavKind)?
      probeMedia,
}) async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final input = await databaseFactory.openDatabase(source,
      options: OpenDatabaseOptions(readOnly: true));
  final rows = await input.query('hk_rules', where: 'coalesce(is_deleted,0)=0');
  await input.close();
  final rules = {
    for (final row in rows) row['title'] as String: HikerRule.fromJson(row),
  };

  final scratch =
      await Directory.systemTemp.createTemp('hiker-electron-corpus-');
  final storage = await databaseFactory.openDatabase(inMemoryDatabasePath);
  await storage.execute('CREATE TABLE hk_storage '
      '(storage_key TEXT PRIMARY KEY, storage_value TEXT, update_time INTEGER)');
  await storage.execute(
      'CREATE TABLE hk_rules (id TEXT, title TEXT, pages TEXT, source_json TEXT)');
  for (final rule in rules.values) {
    await storage.insert('hk_rules', {
      'id': rule.id,
      'title': rule.title,
      'pages': rule.pages,
      'source_json': rule.sourceJson
    });
  }
  AppDatabase.instance.setDatabaseForTesting(storage);

  final allCases = probeMedia != null
      ? const [
          ('全看网', 'detail', 'https://www.qkw1.com/qkwtv/568269.html'),
          ('蜻蜓FM', 'home', ''),
          ('轻云听书', 'home', ''),
          ('书音FM听书', 'home', ''),
          ('粤漫之家', 'home', ''),
          ('哒哒影漫', 'home', ''),
          ('动漫共和国 (纯JS直连版)', 'home', ''),
          ('毒舌电影', 'search', ''),
          ('红果短剧 (1080P超清原生版)', 'home', ''),
          ('腾讯视频 (双端极速官方原生版)', 'home', ''),
        ]
      : const [
          ('鸡语2', 'home', ''),
          (
            '鸡语2',
            'detail',
            'hiker://page/ysfx?rule=鸡语2&r=鸡语2##https://api7.gljlw.com/miyu/'
          ),
          ('道长仓库Pro', 'search', ''),
          ('蜻蜓FM', 'home', ''),
          ('全看网', 'detail', 'https://www.qkw1.com/qkwtv/568269.html'),
          ('LIBVIO', 'home', ''),
          ('毒舌电影', 'search', ''),
          ('规则生成器Pro', 'home', ''),
          ('影视合集', 'home', ''),
        ];

  try {
    final sample = filterRule == null
        ? allCases
        : allCases.where((test) => test.$1 == filterRule).toList();
    final results = <Map<String, Object?>>[];
    var index = 0;
    await Future.wait(sample.take(probeMedia != null ? 1 : 3).map((_) async {
      while (index < sample.length) {
        final (title, entry, requestedTarget) = sample[index++];
        final rule = rules[title];
        if (rule == null) throw StateError('开发库缺少目标规则 $title');
        final watch = Stopwatch()..start();
        final runner = HikerIsolateRunner(
            rule: rule,
            timeout: const Duration(seconds: 40),
            ruleFilesDirectory: scratch.path);
        final outcome = <String, Object?>{'rule': title, 'entry': entry};
        try {
          const keyword = '测试';
          final target = requestedTarget.isNotEmpty
              ? requestedTarget
              : HikerUrlResolver.resolveHikerUrl(
                  (entry == 'search' ? (rule.searchUrl ?? rule.url) : rule.url)
                      .replaceAll('**', Uri.encodeComponent(keyword)),
                  page: 1,
                  category:
                      rule.classUrl?.split('@@').first.split('&').first ?? '',
                );
          await runner.initSandbox(
            currentUrl: target,
            keyword: entry == 'search' ? keyword : '',
            input: target,
            myType: entry == 'search' ? 'search' : 'home',
          );
          var code = '';
          if (entry == 'search') code = rule.searchFind ?? '';
          if (entry == 'detail') {
            final page = target.startsWith('hiker://page/')
                ? target.substring('hiker://page/'.length).split('?').first
                : 'erji';
            code = (rule.detailFindRule?.isNotEmpty ?? false)
                ? rule.detailFindRule!
                : (await runner.getSubPageRule(page) ?? '');
          }
          if (entry != 'home' && code.isEmpty) {
            outcome['status'] = 'missing-entry';
          } else {
            final items = entry == 'home'
                ? await runner.executeHome()
                : await runner.executeCode(code);
            final scriptErrors = items.where((item) =>
                item.title.contains('规则执行异常') || item.title.contains('规则解析失败'));
            outcome['status'] = runner.webViewFailures > 0
                ? 'webview-failure'
                : scriptErrors.isNotEmpty
                    ? 'script-error'
                    : items.isEmpty
                        ? 'empty'
                        : 'items';
            outcome['items'] = items.length;
            if (scriptErrors.isNotEmpty)
              outcome['error'] = scriptErrors.first.title;
            if (items.isNotEmpty) {
              outcome['firstLayout'] = items.first.colType.name;
              if (probeMedia != null && outcome['status'] == 'items') {
                outcome['actions'] =
                    await _followActions(runner, items, target, probeMedia);
              }
            }
          }
        } catch (error) {
          outcome['status'] =
              error is StateError ? 'execution-error' : 'timeout-or-host-error';
          outcome['error'] = error.toString();
        } finally {
          outcome['webViewRequests'] = runner.webViewRequests;
          outcome['webViewFailures'] = runner.webViewFailures;
          outcome['elapsedMs'] = watch.elapsedMilliseconds;
          runner.dispose();
          results.add(outcome);
          await onResult(outcome);
          await runner.closed.timeout(const Duration(seconds: 60));
        }
      }
    }));
    return results;
  } finally {
    AppDatabase.instance.setDatabaseForTesting(null);
    AppDatabase.clearMemoryRuleCache();
    await storage.close();
    if (!path.isWithin(
        Directory.systemTemp.absolute.path, scratch.absolute.path)) {
      throw StateError('Unexpected corpus scratch path');
    }
    await scratch.delete(recursive: true);
  }
}

/// Follow one genuine emitted action at each step without guessing media URLs.
Future<List<Map<String, Object?>>> _followActions(
  HikerIsolateRunner runner,
  List<RuleItem> initialItems,
  String initialTarget,
  Future<Map<String, Object?>> Function(HikerPlaybackEntry, HikerNavKind) probe,
) async {
  final stages = <Map<String, Object?>>[];
  var items = initialItems;
  var current = initialTarget;
  var pageParams = runner.pageParams;
  final visited = <String>{initialTarget};
  for (var hop = 0; hop < 4; hop++) {
    final candidates = items
        .where((item) =>
            (item.url?.isNotEmpty ?? false) && !visited.contains(item.url))
        .toList();
    if (candidates.isEmpty) break;
    RuleItem? selected;
    for (final candidate in candidates) {
      final url = candidate.url!;
      final kind = HikerActionParser.parseNavigation(url).kind;
      if (EpisodeCluster.isPlayableEpisode(candidate) ||
          kind == HikerNavKind.audio ||
          kind == HikerNavKind.video) {
        selected = candidate;
        break;
      }
      if (selected == null &&
          (HikerActionParser.parseRuleAction(url) != null ||
              HikerActionParser.parseScriptAction(url) != null ||
              kind == HikerNavKind.page ||
              (kind == HikerNavKind.unknown &&
                  url.startsWith('http') &&
                  runner.rule.detailFindRule?.isNotEmpty == true))) {
        selected = candidate;
      }
    }
    if (selected == null) {
      stages.add({
        'status': 'no-supported-action',
        'candidateCount': candidates.length
      });
      break;
    }
    final url = selected.url!;
    visited.add(url);
    final navRule = HikerActionParser.parseRuleAction(url);
    final script = HikerActionParser.parseScriptAction(url);
    final nav = HikerActionParser.parseNavigation(url);
    final stage = <String, Object?>{
      'kind': navRule != null
          ? 'rule'
          : script != null
              ? 'lazy'
              : nav.kind.name
    };
    stages.add(stage);
    final actionRunner = HikerIsolateRunner(
      rule: runner.rule,
      timeout: runner.timeout,
      ruleFilesDirectory: runner.ruleFilesDirectory,
    );
    try {
      final htmlDetail = nav.kind == HikerNavKind.unknown &&
          url.startsWith('http') &&
          script == null &&
          runner.rule.detailFindRule?.isNotEmpty == true;
      if (navRule != null ||
          nav.kind == HikerNavKind.page && script == null ||
          htmlDetail) {
        final target = navRule?.targetUrl ?? nav.url;
        final page = target.startsWith('hiker://page/')
            ? target
                .substring('hiker://page/'.length)
                .split(RegExp(r'[?#]'))
                .first
            : '';
        final params = HikerActionDispatcher.extractPageParams(
          selected,
          target,
          pageParams,
        );
        await actionRunner.initSandbox(
            currentUrl: target, input: target, initialPageParams: params);
        current = target;
        final code = htmlDetail
            ? runner.rule.detailFindRule
            : navRule?.inlineRule ?? (await actionRunner.getSubPageRule(page));
        if (code == null || code.isEmpty) {
          stage['status'] = 'missing-page-rule';
          break;
        }
        items = await actionRunner.executeCode(code);
      } else if (script != null) {
        await actionRunner.initSandbox(
          currentUrl: current,
          input: script.baseUrl == 'hiker://empty' ? '' : script.baseUrl,
          initialPageParams: HikerActionDispatcher.extractPageParams(
            selected,
            current,
            pageParams,
          ),
        );
        items = await actionRunner.executeCode('js:${script.code}',
            fromAction: true);
        if (actionRunner.webViewFailures > 0) {
          stage['status'] = 'webview-failure';
          break;
        }
      } else if (nav.kind == HikerNavKind.audio ||
          nav.kind == HikerNavKind.video) {
        final entries = HikerActionParser.parsePlaybackPayload(nav.url);
        final extracted = HikerActionParser.extractUrlAndHeaders(
          nav.url.replaceFirst('video://', ''),
        );
        final sources = entries.isNotEmpty
            ? entries
            : [
                HikerPlaybackEntry(
                    label: 'rule action',
                    url: extracted.url,
                    headers: extracted.headers)
              ];
        final attempts = <Map<String, Object?>>[];
        stage['mediaAttempts'] = attempts;
        for (final media in sources.take(4)) {
          final result = await probe(media, nav.kind);
          attempts.add({'label': media.label, ...result});
          stage.addAll(result);
          if (result['status'] == 'decoded') break;
        }
        break;
      } else {
        stage['status'] = 'non-media-action';
        break;
      }
      pageParams = actionRunner.pageParams;
      stage['items'] = items.length;
      stage['status'] = items.any((item) =>
              item.title.contains('规则执行异常') || item.title.contains('规则解析失败'))
          ? 'script-error'
          : items.isEmpty
              ? 'empty'
              : 'items';
      if (stage['status'] != 'items') break;
    } catch (error) {
      stage['status'] = 'timeout-or-host-error';
      stage['errorType'] = error.runtimeType.toString();
      break;
    } finally {
      stage['webViewRequests'] = actionRunner.webViewRequests;
      stage['webViewFailures'] = actionRunner.webViewFailures;
      actionRunner.dispose();
      await actionRunner.closed.timeout(const Duration(seconds: 30));
    }
  }
  return stages;
}
