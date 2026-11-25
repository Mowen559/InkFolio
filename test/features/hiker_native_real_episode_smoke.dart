import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitType;

import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/engine/hiker_isolate_runner.dart';
import 'package:deepcloud_mobile/core/router/hiker_action.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/core/util/hiker_url_resolver.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focusable_card.dart';
import 'package:deepcloud_mobile/presentation/pages/detail_page.dart';
import 'package:deepcloud_mobile/presentation/pages/player_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

List<T> _widgets<T extends Widget>() {
  final matches = <T>[];
  void visit(Element e) {
    final w = e.widget;
    if (w is T && ModalRoute.of(e)?.isCurrent != false) matches.add(w);
    e.visitChildren(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildren(visit);
  return matches;
}

String? _label(Widget? child) {
  if (child == null) return null;
  if (child is Text) return child.data;
  if (child is Container) {
    final nested = child.child;
    if (nested != null) return _label(nested);
  }
  return null;
}

Future<T> _until<T>(String label, T? Function() check,
    {int seconds = 28}) async {
  final watch = Stopwatch()..start();
  while (watch.elapsed.inSeconds < seconds) {
    final result = check();
    if (result != null) return result;
    await Future<void>.delayed(const Duration(milliseconds: 80));
  }
  throw TimeoutException(label, Duration(seconds: seconds));
}

String _safeSource(String raw) {
  final uri = Uri.tryParse(raw);
  if (uri == null || uri.host.isEmpty) return 'unavailable';
  return uri.host;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AppDatabase.ensureFfiInitialized();
  MediaKit.ensureInitialized();
  final env = Platform.environment;
  final report = File(env['HIKER_EPISODE_REPORT']!);
  final ruleTitle = env['HIKER_EPISODE_RULE']!;
  final navigator = GlobalKey<NavigatorState>();
  runApp(MaterialApp(
    navigatorKey: navigator,
    home: const Scaffold(body: Text('Real episode regression')),
    onGenerateRoute: (settings) {
      if (settings.name != '/player') return null;
      final args = settings.arguments as Map<String, dynamic>;
      return MaterialPageRoute(
          builder: (_) => PlayerPage(
                videoUrl: args['videoUrl'] as String,
                title: args['title'] as String,
                ruleTitle: args['ruleTitle'] as String?,
                detailUrl: args['detailUrl'] as String?,
                episodes:
                    (args['episodes'] as List?)?.cast<Map<String, String>>(),
                initialEpisodeIndex: args['initialEpisodeIndex'] as int? ?? 0,
              ));
    },
  ));
  await WidgetsBinding.instance.endOfFrame;

  Future<void> emit(Map<String, Object?> value) => report.writeAsString(
        '${jsonEncode({'rule': ruleTitle, ...value})}\n',
        mode: FileMode.append,
      );

  var passed = false;
  StreamSubscription<String>? playbackErrors;
  try {
    final source = await databaseFactory.openDatabase(env['HIKER_ELECTRON_DB']!,
        options: OpenDatabaseOptions(readOnly: true));
    final rows = await source
        .query('hk_rules', where: 'title = ?', whereArgs: [ruleTitle]);
    await source.close();
    final rule = HikerRule.fromJson(rows.single);
    final db = await AppDatabase.instance.database;
    await db.rawInsert(
      'INSERT OR REPLACE INTO hk_rules (id,title,url,source_json,pages,find_rule,detail_find_rule,preRule) '
      'VALUES (?,?,?,?,?,?,?,?)',
      [
        rule.id,
        rule.title,
        rule.url,
        rule.sourceJson,
        rule.pages,
        rule.findRule,
        rule.detailFindRule,
        rule.preRule
      ],
    );

    final nav = navigator.currentState!;
    final detailUrl = env['HIKER_EPISODE_DETAIL'];
    if (detailUrl != null) {
      unawaited(nav.push<void>(MaterialPageRoute(
          builder: (_) => DetailPage(
                rule: rule,
                item: RuleItem(
                    title: env['HIKER_EPISODE_TITLE'] ?? rule.title,
                    url: detailUrl),
                targetUrl: detailUrl,
              ))));
    } else {
      final runner = HikerIsolateRunner(rule: rule);
      late final List<RuleItem> items;
      try {
        final target = HikerUrlResolver.resolveHikerUrl(rule.url,
            page: 1,
            category: rule.classUrl?.split('@@').first.split('&').first);
        await runner.initSandbox(currentUrl: target);
        items = await runner.executeHome();
      } finally {
        runner.dispose();
        await runner.closed.timeout(const Duration(seconds: 20));
      }
      final candidates = items.where((item) {
        final url = item.url ?? '';
        final action = HikerActionParser.parseRuleAction(url);
        return (action != null ||
                (rule.hasDetailRule && url.startsWith('http'))) &&
            item.colType.name.startsWith('movie') &&
            item.title.isNotEmpty;
      }).toList();
      final index = int.tryParse(env['HIKER_EPISODE_MOVIE_INDEX'] ?? '') ?? 0;
      await emit({
        'stage': 'home',
        'items': items.length,
        'candidateTitles': candidates.take(7).map((item) => item.title).toList()
      });
      final selected = candidates[index];
      await HikerActionDispatcher.dispatchClick(
        context: nav.context,
        item: selected,
        rule: rule,
        onVarChanged: (_, __) {},
        onRefresh: () {},
        onPlayVideo: (_, __) {},
      );
    }

    final episodeLabel = RegExp(r'^(?:第\s*)?\d+\s*(?:集|话|期|章)?$');
    final buttons = await _until('episode buttons', () {
      final matches = _widgets<TvFocusable>().where((button) {
        final key = button.key;
        return button.onTap != null &&
            key is ValueKey<String> &&
            key.value.startsWith('hiker-detail-episode-') &&
            episodeLabel.hasMatch(_label(button.child)?.trim() ?? '');
      }).toList();
      return matches.length >= 2 ? matches : null;
    });
    final chosen = int.tryParse(env['HIKER_EPISODE_INDEX'] ?? '') ?? 0;
    await emit({
      'stage': 'detail',
      'episodeButtons': buttons.length,
      'selected': _label(buttons[chosen].child)
    });
    buttons[chosen].onTap!();

    final playerPage =
        await _until('player route', () => _widgets<PlayerPage>().firstOrNull);
    final firstIndex = playerPage.initialEpisodeIndex;
    await emit({
      'stage': 'player-route',
      'episodes': playerPage.episodes?.length,
      'initialIndex': firstIndex,
      'routes': [
        for (final ep in (playerPage.episodes ?? []).skip(firstIndex).take(2))
          (() {
            final raw = ep['url'] ?? '';
            final action = HikerActionParser.parseScriptAction(raw);
            final base = Uri.tryParse(action?.baseUrl ?? '');
            return {
              'title': ep['title'],
              'lazy': raw.contains('@lazyRule='),
              'payload': raw.startsWith('{'),
              'action': action == null
                  ? null
                  : {
                      'marker': action.marker,
                      'selector': action.isSelector,
                      'baseHost': base?.host,
                      'codeLength': action.code.length,
                    },
              'navigation': HikerActionParser.parseNavigation(raw).kind.name,
              'urlLength': raw.length,
              'choices': HikerActionParser.parsePlaybackPayload(raw)
                  .map((entry) =>
                      {'name': entry.label, 'host': _safeSource(entry.url)})
                  .toList()
            };
          })(),
      ],
    });

    final player = await _until('native decoder',
        () => _widgets<Video>().firstOrNull?.controller.player);
    playbackErrors = player.stream.error.listen((error) {
      final match =
          RegExp(r'\b(?:401|403|404|429|5[0-9]{2})\b').firstMatch(error);
      final lower = error.toLowerCase();
      unawaited(emit({
        'stage': 'mpv-error',
        'statusCode': match?.group(0),
        'kind': lower.contains('tls') || lower.contains('certificate')
            ? 'tls'
            : lower.contains('format')
                ? 'format'
                : 'media-open-error'
      }));
    });
    Future<(PlayerState, int)> decode(String label, String? previous) async {
      String? uri;
      Duration? start;
      return _until(label, () {
        final state = player.state;
        final current =
            state.playlist.medias.elementAtOrNull(state.playlist.index)?.uri;
        if (current == null ||
            current == previous ||
            !state.playing ||
            (state.width ?? 0) <= 0 ||
            state.duration <= Duration.zero) return null;
        if (uri != current || start == null || state.position < start!) {
          uri = current;
          start = state.position;
          return null;
        }
        final advance = (state.position - start!).inMilliseconds;
        return advance >= 450 ? (state, advance) : null;
      }, seconds: 45);
    }

    final (first, firstAdvance) = await decode('first episode decoded', null);
    final firstUrl = first.playlist.medias[first.playlist.index].uri;
    await emit({
      'stage': 'episode-1-decoded',
      'host': _safeSource(firstUrl),
      'width': first.width,
      'height': first.height,
      'positionMs': first.position.inMilliseconds,
      'advancedMs': firstAdvance
    });

    IconButton? nextButton() => _widgets<IconButton>()
        .where((btn) =>
            btn.onPressed != null &&
            (btn.tooltip == '下一集' ||
                (btn.icon is Icon &&
                    (btn.icon as Icon).icon == Icons.skip_next_rounded)))
        .firstOrNull;
    if (nextButton() == null) {
      final surface = _widgets<GestureDetector>().firstWhere(
          (widget) => widget.key == const ValueKey('hiker-video-surface'));
      surface.onTap!();
    }
    final next = await _until('next episode control', nextButton);
    next.onPressed!();
    final (second, secondAdvance) =
        await decode('next episode decoded', firstUrl);
    final secondUrl = second.playlist.medias[second.playlist.index].uri;
    await emit({
      'stage': 'episode-2-decoded',
      'host': _safeSource(secondUrl),
      'width': second.width,
      'height': second.height,
      'positionMs': second.position.inMilliseconds,
      'advancedMs': secondAdvance
    });
    passed = true;
  } catch (error) {
    await emit({
      'stage': 'error',
      'type': error.runtimeType.toString(),
      'context': error is TimeoutException ? error.message : null,
      'lastText': _widgets<Text>()
          .map((w) => w.data)
          .whereType<String>()
          .take(18)
          .toList()
    });
  } finally {
    await playbackErrors?.cancel();
    await emit({'stage': 'complete', 'passed': passed});
    await ServicesBinding.instance
        .exitApplication(AppExitType.cancelable, passed ? 0 : 1);
  }
}
