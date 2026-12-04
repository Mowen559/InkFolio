import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../player/player_launch_guard.dart';
import '../router/hiker_action_parser.dart';
import '../router/hiker_media_router.dart';
import 'dsl_action_primitives_helper.dart';
import 'dsl_expression_and_extractors.dart';
import 'dsl_history_favorite_bridge.dart';
import 'dsl_host_bridge.dart';
import 'dsl_isolate_executor.dart';
import 'dsl_role_dispatcher.dart';

class DslActionExecutor {
  final DslIsolateExecutor pipelineExecutor;

  const DslActionExecutor({required this.pipelineExecutor});

  static List<dynamic> mergeUniqueRecords(dynamic existing, List<dynamic> incoming) {
    final base = existing is List ? List<dynamic>.from(existing) : <dynamic>[];
    String keyOf(dynamic it) {
      if (it is Map) {
        return '${it['id'] ?? it['url'] ?? it['title'] ?? jsonEncode(it)}';
      }
      return '$it';
    }

    final seen = base.map(keyOf).toSet();
    for (final item in incoming) {
      final k = keyOf(item);
      if (seen.add(k)) {
        base.add(item);
      }
    }
    return base;
  }

  static ({String pipeline, String assignTo})? inferFeedFromActions(List<Map<String, dynamic>> actions) {
    for (final act in actions) {
      if (act['type'] == 'fetchPipeline' && act['pipeline'] != null && act['assignTo'] != null) {
        return (pipeline: act['pipeline'].toString(), assignTo: act['assignTo'].toString());
      }
    }
    return null;
  }

  static Map<String, dynamic> writeStatePath(
    Map<String, dynamic> prev,
    String rawAssignTo,
    dynamic value,
  ) {
    final clean = rawAssignTo.replaceFirst(RegExp(r'^state\.'), '');
    final parts = clean.split('.').where((s) => s.isNotEmpty).toList();
    if (parts.isEmpty) return prev;
    final next = Map<String, dynamic>.from(prev);
    Map<String, dynamic> cur = next;
    for (var i = 0; i < parts.length - 1; i++) {
      final k = parts[i];
      cur[k] = cur[k] is Map ? Map<String, dynamic>.from(cur[k]) : <String, dynamic>{};
      cur = cur[k] as Map<String, dynamic>;
    }
    cur[parts.last] = value;
    return next;
  }

  Future<void> executeActions({
    required List<Map<String, dynamic>> actions,
    required DeepAppPackage pkg,
    required Map<String, dynamic> state,
    required Map<String, dynamic> route,
    required Map<String, dynamic> form,
    Map<String, dynamic>? item,
    int? index,
    Map<String, dynamic>? event,
    CancelToken? cancelToken,
    required void Function(Map<String, dynamic> nextState) onStateUpdated,
    required void Function(String pageKey, Map<String, dynamic> params) onNavigate,
    void Function(String appId, String pageKey, Map<String, dynamic> params)? onNavigateApp,
    Future<bool> Function(String url, String ua)? onAuthChallenge,
    VoidCallback? onOpenRuleDrawer,
    VoidCallback? onSourcesChanged,
    BuildContext? uiContext,
  }) async {
    var workingState = Map<String, dynamic>.from(state);
    var bypassNextFetchCache = false;

    for (final rawAct in actions) {
      if (cancelToken?.isCancelled == true) return;
      final scope = {
        'state': workingState,
        'route': route,
        'form': form,
        if (item != null) 'item': item,
        if (index != null) 'index': index,
        if (event != null) 'event': event,
      };
      final act = Map<String, dynamic>.from(DslExpressionAndExtractors.evaluate(rawAct, scope) as Map);
      final type = act['type']?.toString() ?? '';

      if (type == 'setState' && act['patch'] is Map) {
        final patch = Map<String, dynamic>.from(act['patch']);
        workingState = {...workingState, ...patch};
        final prefPatch = <String, dynamic>{
          if (patch.containsKey('activeSourceId') &&
              '${patch['activeSourceId'] ?? ''}'.trim().isNotEmpty &&
              '${patch['activeSourceId'] ?? ''}'.trim() != 'whitebox-empty') ...{
            'activeSourceId': '${patch['activeSourceId']}'.trim(),
            if (!patch.containsKey('category') && !patch.containsKey('activeCategory')) ...{
              'category': '',
              'activeCategory': '',
            },
          },
          if (patch.containsKey('category') || patch.containsKey('activeCategory')) ...{
            'category': '${patch['category'] ?? patch['activeCategory'] ?? ''}'.trim(),
            'activeCategory': '${patch['category'] ?? patch['activeCategory'] ?? ''}'.trim(),
          },
        };
        if (prefPatch.isNotEmpty) {
          workingState = {...workingState, 'prefs': await DslHostBridge.saveAppPrefs(pkg.id, prefPatch)};
        }
        onStateUpdated(workingState);
      } else if (type == 'setPref') {
        final key = '${act['key'] ?? ''}';
        final prefs = await DslHostBridge.saveAppPref(pkg.id, key, act['value']);
        workingState = {
          ...workingState,
          'prefs': prefs,
          if (key == 'activeSourceId' && '${act['value'] ?? ''}'.trim().isNotEmpty)
            'activeSourceId': '${act['value']}'.trim(),
          if (key == 'category' || key == 'activeCategory')
            'category': '${act['value'] ?? ''}'.trim(),
        };
        onStateUpdated(workingState);
      } else if (type == 'openModal' && uiContext != null && uiContext.mounted) {
        final modalForm = await DslHostBridge.showDslModal(uiContext, act);
        if (modalForm != null && rawAct['onSubmit'] is List && uiContext.mounted) {
          final submitActs = (rawAct['onSubmit'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
          await executeActions(
            actions: submitActs,
            pkg: pkg,
            state: workingState,
            route: route,
            form: {...form, ...modalForm},
            item: item,
            index: index,
            event: event,
            cancelToken: cancelToken,
            onStateUpdated: (next) {
              workingState = next;
              onStateUpdated(next);
            },
            onNavigate: onNavigate,
            onNavigateApp: onNavigateApp,
            onAuthChallenge: onAuthChallenge,
            onOpenRuleDrawer: onOpenRuleDrawer,
            uiContext: uiContext,
          );
        }
      } else if (type == 'openHost' && uiContext != null && uiContext.mounted) {
        final openRes = await DslActionPrimitivesHelper.executeOpenHost(
          uiContext: uiContext,
          act: act,
          pkg: pkg,
          workingState: workingState,
          route: route,
          onOpenRuleDrawer: onOpenRuleDrawer,
        );
        if (!identical(openRes.state, workingState)) {
          workingState = openRes.state;
          onStateUpdated(workingState);
        }
        bypassNextFetchCache = true;
        if (openRes.changed) {
          pipelineExecutor.evictPipelineCache(pkg.id);
          onSourcesChanged?.call();
        }
      } else if (type == 'fetchPipeline') {
        final pipeName = act['pipeline']?.toString() ?? '';
        final assignTo = act['assignTo']?.toString();
        final isAppend = act['mode'] == 'append';
        var out = await pipelineExecutor.execute(
          pkg,
          pipeName,
          {...scope, 'params': act['params'] ?? const {}},
          cancelToken: cancelToken,
          bypassCache: bypassNextFetchCache || act['bypassCache'] == true,
          onPartialData: (!isAppend && assignTo != null && assignTo.isNotEmpty)
              ? (partial) {
                  if (cancelToken?.isCancelled == true) return;
                  workingState = writeStatePath(workingState, assignTo, partial);
                  onStateUpdated(workingState);
                }
              : null,
        );
        if (out.authChallengeRequired != null && onAuthChallenge != null) {
          final ok = await onAuthChallenge(
            out.authChallengeRequired!['url']?.toString() ?? '',
            out.authChallengeRequired!['ua']?.toString() ?? '',
          );
          if (ok) {
            pipelineExecutor.evictPipelineCache(pkg.id, pipeName);
            out = await pipelineExecutor.execute(pkg, pipeName, scope, cancelToken: cancelToken, bypassCache: true);
          }
        }
        if (assignTo != null && assignTo.isNotEmpty) {
          final cleanKey = assignTo.replaceFirst(RegExp(r'^state\.'), '');
          final nextVal = (isAppend && out.data is List)
              ? mergeUniqueRecords(DslExpressionAndExtractors.readPath(workingState, cleanKey), out.data as List)
              : out.data;
          workingState = writeStatePath(workingState, assignTo, nextVal);
          onStateUpdated(workingState);
        }
        if (uiContext != null && uiContext.mounted) {
          DslRoleDispatcher.maybeNotifyMissingRole(
            uiContext,
            pipeName,
            onOpenMarket: () {
              if (uiContext.mounted) {
                DslHostBridge.handleOpenHost(uiContext, 'market', params: const {'category': 'tool'});
              }
            },
          );
        }
      } else if (type == 'submitForm') {
        final pipeName = act['pipeline']?.toString();
        if (pipeName != null && pipeName.isNotEmpty) {
          final out = await pipelineExecutor.execute(pkg, pipeName, scope, cancelToken: cancelToken, bypassCache: true);
          final assignTo = act['assignTo']?.toString();
          if (assignTo != null && assignTo.isNotEmpty) {
            workingState = writeStatePath(workingState, assignTo, out.data);
            onStateUpdated(workingState);
          }
        }
      } else if (type == 'navigate') {
        final targetApp = act['app']?.toString().trim() ?? '';
        final nextPage = act['page']?.toString() ?? pkg.entryPage;
        final params = act['params'] is Map ? Map<String, dynamic>.from(act['params']) : <String, dynamic>{};
        if (targetApp.isNotEmpty && targetApp != pkg.id && onNavigateApp != null) {
          onNavigateApp(targetApp, nextPage, params);
        } else {
          onNavigate(nextPage, params);
        }
      } else if (type == 'openSearch' && uiContext != null && uiContext.mounted) {
        final kw = '${act['keyword'] ?? ''}'.trim();
        if (kw.isNotEmpty) {
          Navigator.of(uiContext).pushNamed('/search', arguments: {'initialKeyword': kw});
        }
      } else if (type == 'playMedia' && uiContext != null && uiContext.mounted) {
        await _handlePlayMedia(uiContext, act, pkg, scope, cancelToken);
      } else if (DslActionPrimitivesHelper.supports(type)) {
        workingState = await DslActionPrimitivesHelper.dispatchAction(
          actionType: type,
          rawAct: rawAct,
          evaluatedAct: act,
          pkg: pkg,
          workingState: workingState,
          route: route,
          form: form,
          pipelineExecutor: pipelineExecutor,
          onStateUpdated: onStateUpdated,
          cancelToken: cancelToken,
          uiContext: uiContext,
          runNestedActions: (acts, nextSt, {extraEvent}) async {
            var nestedState = nextSt;
            await executeActions(
              actions: acts,
              pkg: pkg,
              state: nextSt,
              route: route,
              form: form,
              item: item,
              index: index,
              event: extraEvent ?? event,
              cancelToken: cancelToken,
              onStateUpdated: (s) {
                nestedState = s;
                workingState = s;
                onStateUpdated(s);
              },
              onNavigate: onNavigate,
              onNavigateApp: onNavigateApp,
              onAuthChallenge: onAuthChallenge,
              onOpenRuleDrawer: onOpenRuleDrawer,
              onSourcesChanged: onSourcesChanged,
              uiContext: uiContext,
            );
            return nestedState;
          },
        );
      } else if (type == 'toast' && uiContext != null && uiContext.mounted) {
        final msg = act['message']?.toString() ?? '';
        if (msg.isNotEmpty) {
          ScaffoldMessenger.of(uiContext).showSnackBar(SnackBar(content: Text(msg)));
        }
      }
    }
  }

  static String encodeMultiSourcePayload(dynamic rawUrls, String fallbackUrl) {
    final urls = <String>[];
    if (rawUrls is List) {
      for (final entry in rawUrls) {
        final u = entry is Map ? '${entry['url'] ?? ''}'.trim() : '$entry'.trim();
        if (u.isNotEmpty && !urls.contains(u)) urls.add(u);
      }
    }
    if (urls.isEmpty && fallbackUrl.trim().isNotEmpty) {
      urls.add(fallbackUrl.trim());
    }
    if (urls.isEmpty) return '';
    if (urls.length == 1) return urls.first;
    return jsonEncode({
      'names': List<String>.generate(urls.length, (i) => '优选源 ${i + 1}'),
      'urls': urls,
    });
  }

  static Map? _pickActivePlaylist(List rawPlaylists, Map<String, dynamic> scope) {
    final clicked = scope['item'] is Map ? scope['item'] as Map : null;
    final itemId = '${clicked?['id'] ?? ''}'.trim();
    final itemUrl = '${clicked?['url'] ?? ''}'.trim();
    final itemFlag = '${clicked?['flag'] ?? ''}'.trim();
    final itemName = '${clicked?['name'] ?? ''}'.trim();
    Map? fallback;
    for (final pl in rawPlaylists) {
      if (pl is! Map || pl['episodes'] is! List || (pl['episodes'] as List).isEmpty) continue;
      fallback ??= pl;
      if (clicked == null) break;
      final plName = '${pl['sourceName'] ?? ''}'.trim();
      for (final ep in (pl['episodes'] as List).whereType<Map>()) {
        if (itemId.isNotEmpty && '${ep['id'] ?? ''}'.trim() == itemId) return pl;
        if (itemUrl.isNotEmpty && '${ep['url'] ?? ''}'.trim() == itemUrl) return pl;
        if (itemFlag.isNotEmpty &&
            ('${ep['flag'] ?? plName}'.trim() == itemFlag) &&
            itemName.isNotEmpty &&
            '${ep['name'] ?? ''}'.trim() == itemName) {
          return pl;
        }
      }
    }
    return fallback;
  }

  @visibleForTesting
  static List<Map<String, String>>? extractDrawerEpisodes(Map<String, dynamic> scope) {
    final rawPlaylists = DslExpressionAndExtractors.readPath(scope, 'state.detail.playlists') ??
        DslExpressionAndExtractors.readPath(scope, 'route.playlists') ??
        DslExpressionAndExtractors.readPath(scope, 'item.playlists');
    if (rawPlaylists is! List || rawPlaylists.isEmpty) return null;
    final activePl = _pickActivePlaylist(rawPlaylists, scope);
    final eps = activePl?['episodes'];
    if (eps is! List || eps.isEmpty) return null;
    final plFlag = '${activePl?['sourceName'] ?? ''}'.trim();
    final out = <Map<String, String>>[];
    for (var i = 0; i < eps.length; i++) {
      final ep = eps[i];
      if (ep is! Map) continue;
      final rawUrl = '${ep['url'] ?? ''}'.trim();
      final payload = encodeMultiSourcePayload(ep['urls'], rawUrl);
      if (payload.isEmpty) continue;
      final epFlag = '${ep['flag'] ?? plFlag}'.trim();
      final urlFlags = <String, String>{};
      if (ep['urlFlags'] is Map) {
        (ep['urlFlags'] as Map).forEach((k, v) {
          final key = '$k'.trim();
          final val = '$v'.trim();
          if (key.isNotEmpty && val.isNotEmpty) urlFlags[key] = val;
        });
      }
      if (rawUrl.isNotEmpty && epFlag.isNotEmpty && !urlFlags.containsKey(rawUrl)) {
        urlFlags[rawUrl] = epFlag;
      }
      out.add({
        'title': '${ep['name'] ?? "第 ${i + 1} 集"}',
        'url': payload,
        if (epFlag.isNotEmpty) 'flag': epFlag,
        if (urlFlags.isNotEmpty) 'dslUrlFlags': jsonEncode(urlFlags),
      });
    }
    return out.isNotEmpty ? out : null;
  }

  Future<void> _handlePlayMedia(
    BuildContext context,
    Map<String, dynamic> act,
    DeepAppPackage pkg,
    Map<String, dynamic> scope,
    CancelToken? cancelToken,
  ) async {
    await PlayerLaunchGuard.runGuardedAction(
      dedupeKey: 'dsl:${pkg.id}:${act['url'] ?? act['episodeTitle'] ?? ''}',
      () async {
        var streamUrl = act['url']?.toString() ?? '';
        dynamic candidateUrls = act['urls'] ?? (scope['item'] is Map ? (scope['item'] as Map)['urls'] : null);
        final resolvePipe = act['resolvePlayPipeline']?.toString();
        if (resolvePipe != null && resolvePipe.isNotEmpty) {
          final res = await pipelineExecutor.execute(
            pkg,
            resolvePipe,
            {...scope, 'params': act['params'] ?? const {}},
            cancelToken: cancelToken,
            bypassCache: true,
          );
          if (res.data is Map) {
            if (res.data['urls'] is List) candidateUrls = res.data['urls'];
            if (res.data['url'] != null) streamUrl = res.data['url'].toString();
            final err = '${res.data['error'] ?? ''}'.trim();
            if (err.isNotEmpty && streamUrl.trim().isEmpty && context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
              return;
            }
          } else if (res.data is String) {
            streamUrl = res.data as String;
          }
        }

        final playPayload = encodeMultiSourcePayload(candidateUrls, streamUrl);
        if (playPayload.isEmpty || !context.mounted) return;

        final isAudio = act['mediaType']?.toString() == 'audio';
        final seriesTitle = '${act['title'] ?? pkg.name}'.trim();
        final epTitle = '${act['episodeTitle'] ?? ''}'.trim();
        final fullTitle = '$seriesTitle $epTitle'.trim();
        final playbackCtx = DslHistoryFavoriteBridge.buildPlaybackContext(
          pkg: pkg,
          act: act,
          scope: scope,
        );
        final drawerEpisodes = extractDrawerEpisodes(scope);
        var epIndex = scope['index'] is int ? scope['index'] as int : 0;
        if (drawerEpisodes != null && epTitle.isNotEmpty) {
          final hitIdx = drawerEpisodes.indexWhere((e) => e['title'] == epTitle);
          if (hitIdx >= 0) epIndex = hitIdx;
        }
        final safeEpIndex = drawerEpisodes != null ? epIndex.clamp(0, drawerEpisodes.length - 1) : 0;
        final routeInitPos = scope['route'] is Map ? (scope['route']['initialProgress'] as num?)?.toInt() : null;

        unawaited(
          DslHistoryFavoriteBridge.recordInitialPlaybackHistory(
            pkg: pkg,
            seriesTitle: seriesTitle,
            episodeTitle: epTitle,
            detailUri: playbackCtx.detailUri,
            videoUrl: isAudio && streamUrl.isNotEmpty ? streamUrl : playPayload,
            coverUrl: playbackCtx.coverUrl,
            mediaType: isAudio ? 'audio' : 'video',
            sourceRef: playbackCtx.sourceRef,
            detailExtra: playbackCtx.detailExtra,
            episodes: drawerEpisodes,
            episodeIndex: safeEpIndex,
          ),
        );

        if (isAudio) {
          HikerMediaRouter.open(
            context,
            HikerNavigation(kind: HikerNavKind.audio, url: streamUrl.isNotEmpty ? streamUrl : playPayload),
            title: fullTitle,
            coverUrl: playbackCtx.coverUrl.isNotEmpty ? playbackCtx.coverUrl : null,
            ruleTitle: pkg.name,
            detailUrl: playbackCtx.detailUri.isNotEmpty ? playbackCtx.detailUri : null,
            sourceUrl: playbackCtx.sourceRef,
            pageParams: playbackCtx.detailExtra,
          );
          return;
        }

        HikerMediaRouter.open(
          context,
          HikerNavigation(kind: HikerNavKind.video, url: playPayload),
          title: fullTitle,
          coverUrl: playbackCtx.coverUrl.isNotEmpty ? playbackCtx.coverUrl : null,
          ruleTitle: pkg.name,
          detailUrl: playbackCtx.detailUri.isNotEmpty ? playbackCtx.detailUri : null,
          sourceUrl: playbackCtx.sourceRef,
          onVideo: (url, title) {
            PlayerLaunchGuard.pushNamedVideoPlayer(
              context,
              arguments: {
                'videoUrl': url,
                'sourceUrl': playbackCtx.sourceRef,
                'title': title,
                'seriesTitle': seriesTitle,
                'ruleTitle': pkg.name,
                if (playbackCtx.detailUri.isNotEmpty) 'detailUrl': playbackCtx.detailUri,
                'detailExtra': playbackCtx.detailExtra,
                if (drawerEpisodes != null) 'episodes': drawerEpisodes,
                'initialEpisodeIndex': safeEpIndex,
                if (routeInitPos != null && routeInitPos > 3) 'initialPosition': Duration(seconds: routeInitPos),
              },
            );
          },
        );
      },
    );
  }
}
