import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import '../../domain/models/rule.dart';
import '../engine/hiker_isolate_runner.dart';
import '../network/http_client.dart';
import '../router/hiker_action_parser.dart';
import 'danmaku_service.dart';

/// 弹幕插件匹配结果
class DanmakuMatchResult {
  final List<DanmakuItem> items;
  final String sourceLabel;

  const DanmakuMatchResult({
    required this.items,
    required this.sourceLabel,
  });
}

/// 通用视频弹幕插件调度中枢 (DanmakuPluginProvider)
///
/// 遵循规范 6.3 与铁律四（中立测试器定位）：
/// 1. Priority 1: 直链/参数自带弹幕 (提取 ;danmaku= 或 extra.danmaku)；
/// 2. Priority 2: 动态探测本地已安装弹幕规则 (如《dm盒子》等)，沙箱中继匹配；
/// 3. Priority 3: 弹弹play (DDP) Weeblify 镜像与免签接口兜底；
/// 4. 脱机自治与零崩溃：任何环节失败/超时均静默降级。
class DanmakuPluginProvider {
  static final DanmakuPluginProvider instance = DanmakuPluginProvider._();
  DanmakuPluginProvider._();

  /// 依据视频直链、片名和集数，执行三级弹幕全景加载管道
  Future<DanmakuMatchResult?> loadDanmaku({
    required String videoUrl,
    required String seriesTitle,
    String episodeTitle = '',
    Map<String, dynamic>? extra,
  }) async {
    // Priority 1: 直链参数或 extra 显式自带弹幕
    final directResult = await _tryExtractDirectDanmaku(
      videoUrl: videoUrl,
      extra: extra,
    );
    if (directResult != null && directResult.items.isNotEmpty) {
      return directResult;
    }

    // Priority 2: 本地弹幕插件规则匹配 (如《dm盒子》)
    final pluginResult = await _tryMatchFromLocalPlugin(
      videoUrl: videoUrl,
      seriesTitle: seriesTitle,
      episodeTitle: episodeTitle,
    );
    if (pluginResult != null && pluginResult.items.isNotEmpty) {
      return pluginResult;
    }

    // Priority 3: 弹弹play 官方 / Weeblify 镜像双擎网关兜底
    final ddpItems = await DanmakuService.instance.fetchDanmaku(
      seriesTitle: seriesTitle,
      episodeTitle: episodeTitle,
    );
    if (ddpItems.isNotEmpty) {
      return DanmakuMatchResult(
        items: ddpItems,
        sourceLabel: '弹弹play匹配',
      );
    }

    return null;
  }

  /// Priority 1: 提取直链自带的 danmaku 路径或 URL
  Future<DanmakuMatchResult?> _tryExtractDirectDanmaku({
    required String videoUrl,
    Map<String, dynamic>? extra,
  }) async {
    String? danmakuTarget;

    // 1. 从 extra 参数提取
    if (extra != null) {
      danmakuTarget = extra['danmaku']?.toString() ?? extra['danmu']?.toString();
    }

    // 2. 从 videoUrl 参数中提取 `;danmaku=` 或 `#danmaku=`
    if (danmakuTarget == null || danmakuTarget.isEmpty) {
      final match = RegExp(r'[;#]danma?ku=([^;#&]+)', caseSensitive: false).firstMatch(videoUrl);
      if (match != null) {
        danmakuTarget = Uri.decodeComponent(match.group(1) ?? '');
      }
    }

    if (danmakuTarget == null || danmakuTarget.trim().isEmpty) return null;
    return await _loadDanmakuFromPath(danmakuTarget.trim(), label: '源站自带');
  }

  /// Priority 2: 探测本地已安装的弹幕规则 (如《dm盒子》)
  Future<DanmakuMatchResult?> _tryMatchFromLocalPlugin({
    required String videoUrl,
    required String seriesTitle,
    required String episodeTitle,
  }) async {
    try {
      final rules = await AppDatabase.instance.getAllRules();
      HikerRule? dmRule;
      for (final r in rules) {
        final t = r.title.toLowerCase();
        if (t.contains('dm盒子') || t.contains('弹幕') || t.contains('danmaku')) {
          dmRule = r;
          break;
        }
      }
      if (dmRule == null) return null;

      // 提取纯净视频链接（剥离海阔标记）
      final cleanUrl = HikerActionParser.extractUrlAndHeaders(videoUrl).url;
      if (cleanUrl.isEmpty) return null;

      // 若规则包含 videoDm.js 或对应子页面，通过沙箱调用其 getFor 接口
      final script = '''
        (function() {
          try {
            var mod = \$.require('hiker://page/videoDm.js?rule=${dmRule.title}');
            if (mod && typeof mod.getFor === 'function') {
              return mod.getFor('$cleanUrl', ['$cleanUrl'], ['$episodeTitle'], {});
            }
          } catch(e) {
            log('调用弹幕规则异常: ' + e);
          }
          return null;
        })()
      ''';

      final items = await HikerIsolateRunner.execute(
        rule: dmRule,
        currentUrl: dmRule.url,
        codeToExecute: script,
        timeout: const Duration(seconds: 4),
      );

      // 检查沙箱返回值或由规则写入的弹幕文件
      for (final it in items) {
        final itemUrl = it.url ?? '';
        final target = itemUrl.isNotEmpty ? itemUrl : (it.extra['danmaku']?.toString() ?? '');
        if (target.isNotEmpty) {
          final res = await _loadDanmakuFromPath(target, label: '${dmRule.title} 匹配');
          if (res != null) return res;
        }
      }
    } catch (e) {
      debugPrint('[DanmakuPluginProvider] 本地弹幕插件匹配异常 (静默降级): $e');
    }
    return null;
  }

  /// 依据路径 (hiker://files/ 或 http(s)://) 载入并解析弹幕
  Future<DanmakuMatchResult?> _loadDanmakuFromPath(String pathStr, {required String label}) async {
    try {
      String content = '';
      if (pathStr.startsWith('http://') || pathStr.startsWith('https://')) {
        content = await AppHttpClient.instance.fetchText(pathStr, timeoutMs: 4000, silent: true);
      } else if (pathStr.startsWith('hiker://files/') || pathStr.startsWith('file://') || pathStr.startsWith('/')) {
        final localPath = pathStr.replaceFirst('file://', '').replaceFirst('hiker://files/', '');
        final file = File(localPath);
        if (await file.exists()) {
          content = await file.readAsString();
        }
      }

      if (content.isEmpty) return null;

      // 若为 XML 格式，按 B站/海阔标准解析
      if (content.contains('<d')) {
        final items = DanmakuItem.parseXmlDanmaku(content);
        if (items.isNotEmpty) {
          return DanmakuMatchResult(items: items, sourceLabel: label);
        }
      }

      // 若为 JSON 列表格式 (形如 [[time, mode, color, ...]])
      if (content.trim().startsWith('[')) {
        final dynamic decoded = jsonDecode(content);
        if (decoded is List) {
          final items = decoded
              .whereType<List>()
              .map((it) => DanmakuItem.fromDdpList(it))
              .toList();
          if (items.isNotEmpty) {
            return DanmakuMatchResult(items: items, sourceLabel: label);
          }
        }
      }
    } catch (_) {}
    return null;
  }
}
