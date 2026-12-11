import 'dsl_credential_broker.dart';
import 'dsl_state_helpers.dart';
import 'dsl_capability_policy.dart';
import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../player/player_launch_guard.dart';
import '../router/hiker_action_parser.dart';
import '../router/hiker_media_router.dart';
import 'dsl_action_condition_helper.dart';
import 'dsl_action_primitives_helper.dart';
import 'dsl_audio_queue_builder.dart';
import 'dsl_episode_play_resolver.dart';
import 'dsl_expression_and_extractors.dart';
import 'dsl_function_runner.dart';
import 'dsl_hiker_interop_helper.dart';
import 'dsl_history_favorite_bridge.dart';
import 'dsl_host_bridge.dart';
import 'dsl_isolate_executor.dart';
import 'dsl_modal_dialog_helper.dart';
import 'dsl_protocol_router_helper.dart';
import 'dsl_v2_action_helper.dart';
import 'dsl_web_embed_controller.dart';

class DslActionExecutor {
  final DslIsolateExecutor pipelineExecutor;
  final bool Function(Map<String, dynamic> playbackArgs)? onPlayInlineVideo;
  final DslWebEmbedRegistry? webRegistry;

  const DslActionExecutor({required this.pipelineExecutor, this.onPlayInlineVideo, this.webRegistry});

  static List<dynamic> mergeUniqueRecords(dynamic existing, List<dynamic> incoming) =>
      DslStateHelpers.mergeUniqueRecords(existing, incoming);

  static ({String pipeline, String assignTo})? inferFeedFromActions(List<Map<String, dynamic>> actions, {Map<String, dynamic>? state}) =>
      DslActionPrimitivesHelper.inferFeedFromActions(actions, state: state);

  static Map<String, dynamic> writeStatePath(Map<String, dynamic> prev, String path, dynamic value) =>
      DslStateHelpers.writeStatePath(prev, path, value);

  Future<void> executeActions({
    required List<Map<String, dynamic>> actions,
    required DeepAppPackage pkg,
    required Map<String, dynamic> state,
    Map<String, dynamic> appState = const {},
    required Map<String, dynamic> route,
    required Map<String, dynamic> form,
    Map<String, dynamic>? item,
    int? index,
    List<Map<String, dynamic>>? siblingItems,
    Map<String, dynamic>? event,
    CancelToken? cancelToken,
    required void Function(Map<String, dynamic> nextState) onStateUpdated,
    void Function(Map<String, dynamic> nextAppState)? onAppStateUpdated,
    required void Function(String pageKey, Map<String, dynamic> params) onNavigate,
    void Function(String pageKey, Map<String, dynamic> params, String mode, List<Map<String, dynamic>>? onReturn)? onNavigateEx,
    void Function(int delta, Map<String, dynamic>? result)? onNavigateBack,
    FutureOr<bool> Function(String appId, String pageKey, Map<String, dynamic> params)? onNavigateApp,
    Future<bool> Function(String url, String ua)? onAuthChallenge,
    VoidCallback? onOpenRuleDrawer,
    VoidCallback? onSourcesChanged,
    DslWebEmbedRegistry? webRegistry,
    BuildContext? uiContext,
  }) async {
    var workingState = Map<String, dynamic>.from(state);
    var workingAppState = Map<String, dynamic>.from(appState);
    var bypassNextFetchCache = false;
    final resolvedSiblings = siblingItems ??
        (event?['__siblingItems'] is List
            ? (event!['__siblingItems'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
            : null);
    Future<Map<String, dynamic>> runSub(
      List<Map<String, dynamic>> subActs, {
      Map<String, dynamic>? baseState,
      Map<String, dynamic>? extraForm,
      Map<String, dynamic>? extraEvent,
    }) async {
      var nestedState = baseState ?? workingState;
      await executeActions(
        actions: subActs,
        pkg: pkg,
        state: nestedState,
        appState: workingAppState,
        route: route,
        form: extraForm != null ? {...form, ...extraForm} : form,
        item: item,
        index: index,
        siblingItems: siblingItems,
        event: extraEvent ?? event,
        cancelToken: cancelToken,
        onStateUpdated: (s) {
          nestedState = s;
          if (baseState == null) {
            workingState = s;
            onStateUpdated(s);
          }
        },
        onAppStateUpdated: (nextApp) {
          workingAppState = nextApp;
          onAppStateUpdated?.call(nextApp);
        },
        onNavigate: onNavigate,
        onNavigateEx: onNavigateEx,
        onNavigateBack: onNavigateBack,
        onNavigateApp: onNavigateApp,
        onAuthChallenge: onAuthChallenge,
        onOpenRuleDrawer: onOpenRuleDrawer,
        onSourcesChanged: onSourcesChanged,
        webRegistry: webRegistry,
        uiContext: uiContext,
      );
      return nestedState;
    }

    for (final rawAct in actions) {
      if (cancelToken?.isCancelled == true) return;
      final scope = {
        'state': workingState,
        'appState': workingAppState,
        'route': route,
        if (!pkg.isStrictContract) 'params': route,
        'form': form,
        if (item != null) 'item': item,
        if (index != null) 'index': index,
        if (event != null) 'event': event,
      };
      if (!DslActionConditionHelper.matches(rawAct['when'], scope)) continue;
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
      } else if (type == 'setAppState' && act['patch'] is Map) {
        workingAppState = {...workingAppState, ...Map<String, dynamic>.from(act['patch'])};
        onAppStateUpdated?.call(workingAppState);
      } else if (type == 'parallel' && rawAct['actions'] is List) {
        final subActs = (rawAct['actions'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        workingState = await DslV2ActionHelper.executeParallel(
          subActs: subActs,
          workingState: workingState,
          runSub: runSub,
          onStateUpdated: onStateUpdated,
        );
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
        await DslModalDialogHelper.handleOpenModal(
          uiContext: uiContext,
          rawAct: rawAct,
          evaluatedAct: act,
          runNested: (nestedActs, {extraForm, extraEvent}) =>
              runSub(nestedActs, extraForm: extraForm, extraEvent: extraEvent),
        );
      } else if (type == 'openHost' && uiContext != null && uiContext.mounted) {
        await pipelineExecutor.capabilityPolicy.run(DslIsolateExecutor.principalFor(pkg), () => DslCapabilityPolicy.require('hostAction', '${act['target'] ?? ''}'), token: cancelToken);
        if (!uiContext.mounted) return;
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
      } else if (type == 'fetchPipeline' || type == 'submitForm' || type == 'callRole') {
        workingState = await DslV2ActionHelper.executePipelineAction(
          isSubmit: type == 'submitForm',
          rawAct: rawAct,
          act: act,
          pkg: pkg,
          scope: scope,
          route: route,
          workingState: workingState,
          bypassNextFetchCache: bypassNextFetchCache,
          pipelineExecutor: pipelineExecutor,
          onStateUpdated: onStateUpdated,
          runSub: runSub,
          cancelToken: cancelToken,
          onAuthChallenge: onAuthChallenge,
          uiContext: uiContext,
        );
      } else if (type == 'navigate') {
        await DslProtocolRouterHelper.handleNavigate(
          rawAct: rawAct, act: act, pkg: pkg, pipelineExecutor: pipelineExecutor,
          onNavigate: onNavigate, onNavigateEx: onNavigateEx,
          onNavigateApp: onNavigateApp == null ? null : (a, p, m) async => await onNavigateApp(a, p, m),
          runFallback: (fb) => runSub(fb),
        );
      } else if (type == 'navigateBack') {
        final delta = int.tryParse('${act['delta'] ?? 1}') ?? 1;
        final res = act['result'] is Map ? Map<String, dynamic>.from(act['result']) : null;
        onNavigateBack?.call(delta < 1 ? 1 : delta, res);
        return;
      } else if (type == 'openSearch' && uiContext != null && uiContext.mounted) {
        final kw = '${act['keyword'] ?? ''}'.trim();
        if (kw.isNotEmpty) {
          Navigator.of(uiContext).pushNamed('/search', arguments: {'initialKeyword': kw});
        }
      } else if (type == 'playMedia' && uiContext != null && uiContext.mounted) {
        await _handlePlayMedia(uiContext, rawAct, act, pkg, scope, resolvedSiblings, cancelToken);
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
          runNestedActions: (acts, nextSt, {extraEvent}) =>
              runSub(acts, baseState: nextSt, extraEvent: extraEvent),
        );
      } else if (type == 'runFunction') {
        final out = await DslFunctionRunner.execute(
          pkg: pkg, step: act, stepCtx: scope, inputData: workingState,
          customRunner: pipelineExecutor.customFunctionRunner, cancelToken: cancelToken,
        );
        final assignTo = act['assignTo']?.toString() ?? '';
        if (assignTo.isNotEmpty) {
          workingState = writeStatePath(workingState, assignTo, out);
          onStateUpdated(workingState);
        }
      } else if (type == 'openHikerPage') {
        await DslHikerInteropHelper.handleOpenHikerPage(
          uiContext: uiContext, rawAct: rawAct, evaluatedAct: act, runFallback: runSub,
        );
      } else if (type == 'toast' && uiContext != null && uiContext.mounted) {
        final msg = act['message']?.toString() ?? '';
        if (msg.isNotEmpty) {
          ScaffoldMessenger.of(uiContext).showSnackBar(SnackBar(content: Text(msg)));
        }
      } else if (type == 'webCommand') {
        final reg = webRegistry ?? this.webRegistry;
        if (reg != null) {
          final res = await reg.dispatchCommand(act);
          if (!res.ok) {
            final onErr = rawAct['onError'];
            if (onErr is List && onErr.isNotEmpty) {
              await runSub(onErr.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList(), extraEvent: {'error': res.error ?? 'webCommand failed'});
            } else if (res.error != null && uiContext != null && uiContext.mounted) {
              ScaffoldMessenger.of(uiContext).showSnackBar(SnackBar(content: Text(res.error!)));
            }
          }
        }
      }
    }
  }

  static String encodeMultiSourcePayload(dynamic rawUrls, String fallbackUrl, {Map<String, String> fallbackHeaders = const {}}) =>
      DslHikerInteropHelper.encodeMultiSourcePayload(rawUrls, fallbackUrl, fallbackHeaders: fallbackHeaders);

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
      out.add(DslEpisodePlayResolver.buildDrawerEpisodeEntry(
        ep,
        index: i,
        payload: payload,
        flag: epFlag,
        urlFlags: urlFlags,
      ));
    }
    return out.isNotEmpty ? out : null;
  }

  Future<void> _handlePlayMedia(
    BuildContext context,
    Map<String, dynamic> rawAct,
    Map<String, dynamic> act,
    DeepAppPackage pkg,
    Map<String, dynamic> scope,
    List<Map<String, dynamic>>? siblingItems,
    CancelToken? cancelToken,
  ) async {
    await PlayerLaunchGuard.runGuardedAction(
      dedupeKey: 'dsl:${pkg.id}:${act['url'] ?? act['episodeTitle'] ?? ''}',
      () async {
        var streamUrl = act['url']?.toString() ?? '';
        dynamic candidateUrls = act['urls'] ?? (scope['item'] is Map ? (scope['item'] as Map)['urls'] : null);
        var actionHeaders = DslHikerInteropHelper.coerceHeaderMap(act['headers'] ?? act['header']);
        final resolvePipe = act['resolvePlayPipeline']?.toString();
        if (resolvePipe != null && resolvePipe.isNotEmpty) {
          final res = await pipelineExecutor.execute(
            pkg,
            resolvePipe,
            {...scope, 'params': act['params'] ?? const {}},
            cancelToken: cancelToken,
            bypassCache: true,
          );
          final resolvedData = DslCredentialBroker.resolve(res.data, DslIsolateExecutor.principalFor(pkg));
          if (resolvedData is Map) {
            if (resolvedData['urls'] is List) candidateUrls = resolvedData['urls'];
            if (resolvedData['url'] != null) streamUrl = resolvedData['url'].toString();
            actionHeaders = {...actionHeaders, ...DslHikerInteropHelper.coerceHeaderMap(resolvedData['headers'] ?? resolvedData['header'])};
            final err = '${resolvedData['error'] ?? ''}'.trim();
            if (err.isNotEmpty && streamUrl.trim().isEmpty && context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
              return;
            }
          } else if (resolvedData is String) {
            streamUrl = resolvedData;
          }
        }
        if (streamUrl.trim().isEmpty && context.mounted) {
          final playResErr = DslHikerInteropHelper.extractStatePlayError(scope);
          if (playResErr.isNotEmpty) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(playResErr)));
            return;
          }
        }
        actionHeaders = Map<String, String>.from(DslCredentialBroker.resolve(actionHeaders, DslIsolateExecutor.principalFor(pkg)) as Map);
        streamUrl = DslHikerInteropHelper.packHeadersIntoUrl(streamUrl, actionHeaders);

        final playPayload = encodeMultiSourcePayload(candidateUrls, streamUrl, fallbackHeaders: actionHeaders);
        if (playPayload.isEmpty || !context.mounted) return;

        final isAudio = DslAudioQueueBuilder.isAudioPlayback(act: act, scope: scope, streamUrl: streamUrl, candidateUrls: candidateUrls);
        final seriesTitle = '${act['title'] ?? pkg.name}'.trim();
        final epTitle = '${act['episodeTitle'] ?? ''}'.trim();
        final fullTitle = '$seriesTitle $epTitle'.trim();
        final playbackCtx = DslHistoryFavoriteBridge.buildPlaybackContext(
          pkg: pkg,
          act: act,
          scope: scope,
        );
        final drawerEpisodes = extractDrawerEpisodes(scope);
        final safeEpIndex = DslEpisodePlayResolver.resolveEpisodeIndex(
          scope: scope,
          drawerEpisodes: drawerEpisodes,
          epTitle: epTitle,
        );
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
          final queue = DslAudioQueueBuilder.buildQueue(
            pkg: pkg,
            rawAct: rawAct,
            evaluatedAct: act,
            scope: scope,
            resolvedUrl: streamUrl.isNotEmpty ? streamUrl : playPayload,
            siblingItems: siblingItems,
          );
          HikerMediaRouter.open(
            context,
            HikerNavigation(kind: HikerNavKind.audio, url: queue.current.url),
            title: fullTitle,
            coverUrl: playbackCtx.coverUrl.isNotEmpty ? playbackCtx.coverUrl : null,
            ruleTitle: pkg.name,
            detailUrl: playbackCtx.detailUri.isNotEmpty ? playbackCtx.detailUri : null,
            sourceUrl: playbackCtx.sourceRef,
            pageParams: queue.current.pageParams,
            explicitTrack: queue.current,
            explicitPlaylist: queue.playlist,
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
            final playbackArgs = <String, dynamic>{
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
            };
            if (onPlayInlineVideo != null && onPlayInlineVideo!(playbackArgs)) return;
            PlayerLaunchGuard.pushNamedVideoPlayer(context, arguments: playbackArgs);
          },
        );
      },
    );
  }
}
