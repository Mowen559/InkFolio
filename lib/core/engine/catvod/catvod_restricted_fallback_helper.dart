import 'dart:async';
import 'package:dio/dio.dart';
import '../../toolkits/dsl_resource_source_store.dart';
import '../../toolkits/lan_tvbox_relay_helper.dart';
import '../../toolkits/toolkit_models.dart';
import 'catvod_ios_jsc_runner.dart';
import 'catvod_node_host_client.dart';

/// iOS / 受限环境下 CatVod（`tvbox_cat`）的统一降级与局域网协同桥接器
///
/// 策略顺序：
/// 1. 在 iOS 优先交由 `CatVodIosJscRunner` 尝试纯 JS 进程内运行；
/// 2. 若源码依赖 Node 原生扩展或本地运行失败，则尝试 `LanTvboxRelayHelper.tryRelayOnDesktop`
///    转发至已配对的局域网桌面/Android 节点；
/// 3. 未配对节点时，返回带 `isIos: true` 的结构化桌面协同引导卡片或探测诊断说明。
class CatVodRestrictedFallbackHelper {
  CatVodRestrictedFallbackHelper._();

  static bool get isRestrictedIosOrSandbox =>
      LanTvboxRelayHelper.isIosOrRestricted ||
      CatVodNodeHostClient.instance.useIosJscHost;

  static Future<dynamic> executeCatalogStageWithRelay(
    ToolkitResourceEntry entry, {
    required String stage,
    required Map<String, dynamic> step,
    required Dio dio,
    CancelToken? cancelToken,
    required Future<dynamic> Function() localRunner,
  }) async {
    dynamic localData;
    String? localErr;
    bool forceRelay = false;
    try {
      localData = await runZoned(localRunner, zoneValues: const {#dcPreserveCatVodErr: true});
      if (localData is Map && localData['__err'] != null) {
        localErr = '${localData['__err']}';
        forceRelay = localData['__requiresLanRelay'] == true;
      }
    } catch (e) {
      localErr = e.toString();
      forceRelay = true;
    }

    if (localErr == null && !forceRelay && !LanTvboxRelayHelper.isEmptyOrUnsupported(localData)) {
      return localData;
    }

    if (!isRestrictedIosOrSandbox) {
      return localData;
    }

    final relay = await LanTvboxRelayHelper.tryRelayOnDesktop(
      entry,
      stage: stage,
      step: step,
      dio: dio,
      cancelToken: cancelToken,
      forceRelay: true,
    );
    if (relay.handled) {
      return relay.data;
    }

    final itemId = '${step['id'] ?? step['detailUrl'] ?? ''}'.trim();
    final title = '${step['title'] ?? ''}'.trim();
    final extractedErr = localErr ?? LanTvboxRelayHelper.extractLocalDiagnostic(localData);
    return LanTvboxRelayHelper.buildDesktopGuidance(
      stage: stage,
      itemId: itemId,
      title: title,
      hasConfiguredPeer: relay.hasPeer,
      localError: extractedErr,
      remoteError: relay.error,
      isIos: true,
    );
  }

  /// 对直连 RPC / 探活场景的 iOS 局域网协同包装
  static Future<Map<String, dynamic>> probeWithRelay(
    String sourceId,
    String dirPath,
    Dio dio,
  ) async {
    final res = await CatVodNodeHostClient.instance.probeSource(sourceId, dirPath, dio);
    if (res['ok'] == true || !isRestrictedIosOrSandbox) {
      return res;
    }
    final entry = (sourceId.isNotEmpty ? await DslResourceSourceStore.findById(sourceId) : null) ??
        ToolkitResourceEntry(
          id: sourceId.isNotEmpty ? sourceId : 'catvod_probe_${dirPath.hashCode}',
          kind: 'tvbox_cat',
          title: 'CatVod 猫源',
          baseUrl: dirPath,
        );
    final relay = await LanTvboxRelayHelper.tryRelayOnDesktop(
      entry,
      stage: 'categories',
      step: {'sourceId': entry.id, 'category': ''},
      dio: dio,
      forceRelay: true,
    );
    if (relay.handled && relay.data is List && (relay.data as List).isNotEmpty) {
      final clsCount = ((relay.data as List).length - 1).clamp(0, 999);
      return {
        'ok': true,
        'note': '$clsCount 分类 · 局域网协同可用',
        'ms': res['ms'] ?? 0,
        'relayed': true,
      };
    }
    return {
      ...res,
      if (res['requiresLanRelay'] != true)
        'requiresLanRelay': CatVodIosJscRunner.instance.lastLoadRequiresLanRelay(dirPath),
    };
  }
}
