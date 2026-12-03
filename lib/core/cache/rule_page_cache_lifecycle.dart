import 'dart:async';
import 'dart:ui' show AppExitResponse;
import 'package:flutter/widgets.dart';
import '../../domain/models/col_type.dart';
import '../../domain/models/rule_item.dart';
import '../database/app_database.dart';
import '../engine/isolate/isolate_assets_and_storage.dart';
import '../engine/isolate/isolate_warm_pool.dart';
import '../player/hiker_media_action.dart';

/// 小程序页面缓存（`hk_rule_cache`）与瞬态搜索变量生命周期自动清理守卫
///
/// 核心职责：
/// 1. 退出软件（`onExitRequested` / `onDetach`）自动清理所有小程序页面快照缓存与瞬态搜索关键词；
/// 2. 冷启动首帧前兜底清空遗留快照与瞬态搜索变量（防御强杀/崩溃未触发退出回调导致旧页面残留）；
/// 3. 绝不触碰用户规则、配置、收藏、观看历史及云端/站点登录态；
/// 4. 统一拦截「加载第X页中，进度：...」及搜索结果等瞬态页面，禁止写入持久化缓存。
class RulePageCacheLifecycle {
  RulePageCacheLifecycle._();

  static AppLifecycleListener? _listener;
  static bool _isCleaning = false;

  static final RegExp _loadingProgressRegex = RegExp(
    r'加载第?\s*\d+\s*页中|进度\s*[:：]\s*\d+\s*/\s*\d+|^(?:正在加载中?|加载中)[….\s]*$',
  );
  static final RegExp _htmlTagRegex = RegExp(r'<[^>]+>');

  /// 判断页面条目列表是否为不应落盘缓存的瞬态/加载中/异常/搜索结果快照
  static bool isTransientSnapshot(List<RuleItem> items) {
    if (items.isEmpty) return true;
    final duplicateInputs = items.where((it) => it.colType == ArticleColType.input).length > 1;
    if (duplicateInputs) return true;
    return items.any((it) {
      final rawTitle = it.title;
      final title = rawTitle.replaceAll(_htmlTagRegex, '').trim();
      final url = (it.url ?? '').trim();
      final extraId = (it.extra['id'] ?? '').toString().trim();
      final isSearchInputWithQuery = it.colType == ArticleColType.input &&
          (it.extra['defaultValue'] ?? '').toString().trim().isNotEmpty &&
          (title.contains('搜索') ||
              (it.desc ?? '').contains('搜索') ||
              (it.desc ?? '').contains('关键词') ||
              extraId.endsWith('ss'));
      return title.contains('秒后继续') ||
          url == 'toast://请认真阅读以上内容' ||
          title.contains('规则执行异常') ||
          title == '暂无内容' ||
          title.contains('Python 爬虫执行失败') ||
          title.contains('运行异常') ||
          _loadingProgressRegex.hasMatch(title) ||
          url.contains('ypj-page') ||
          extraId.contains('ypj-page') ||
          extraId == '_nothave' ||
          title.contains('什么资源都没有哦') ||
          isSearchInputWithQuery ||
          rawTitle.contains('color: #1E90FF') ||
          title.contains('搜索历史') ||
          title.contains('条相关影片') ||
          title.contains('相关结果');
    });
  }

  /// 清理瞬态搜索关键词变量（覆盖 SQLite、常驻内存缓存及对应规则温热 Isolate 槽位）
  static Future<void> purgeTransientSearchVars([String? ruleTitle]) async {
    try {
      await IsolateAssetsAndStorage.waitForPendingWrites(
        timeout: const Duration(milliseconds: 250),
      );
      await AppDatabase.instance.clearTransientSearchVars(ruleTitle);
      final cleanTitle = ruleTitle?.trim() ?? '';
      if (cleanTitle.isNotEmpty) {
        HikerIsolateWarmPool.instance.invalidateRule(cleanTitle);
      } else {
        HikerIsolateWarmPool.instance.clear();
      }
    } catch (e) {
      debugPrint('[RulePageCacheLifecycle] 清理瞬态搜索变量异常(已忽略): $e');
    }
  }

  /// 清理所有小程序页面渲染快照、瞬态搜索变量与进程内临时解析缓存（不影响登录态与用户持久化数据）
  static Future<void> purgeRulePageCaches({
    Duration timeout = const Duration(milliseconds: 800),
  }) async {
    if (_isCleaning) return;
    _isCleaning = true;
    try {
      clearHikerMediaActionCache();
      HikerIsolateWarmPool.instance.clear();
      await AppDatabase.instance.clearAllRuleCaches().timeout(timeout, onTimeout: () {});
      await AppDatabase.instance.clearTransientSearchVars().timeout(timeout, onTimeout: () => 0);
    } catch (e) {
      debugPrint('[RulePageCacheLifecycle] 清理小程序页面缓存异常(已忽略): $e');
    } finally {
      _isCleaning = false;
    }
  }

  /// 冷启动时兜底清空上次会话遗留的小程序页面快照
  static Future<void> purgeOnAppStart() => purgeRulePageCaches(
        timeout: const Duration(milliseconds: 1200),
      );

  /// 挂载全局应用生命周期监听：切后台/隐藏/退出时主动合并 WAL，关闭或分离时清空页面缓存
  static void attachExitCleanup() {
    if (_listener != null) return;
    _listener = AppLifecycleListener(
      onPause: () {
        unawaited(AppDatabase.instance.checkpointWal(truncate: true));
      },
      onHide: () {
        unawaited(AppDatabase.instance.checkpointWal(truncate: true));
      },
      onExitRequested: () async {
        await Future.wait([
          purgeRulePageCaches(),
          AppDatabase.instance.checkpointWal(truncate: true),
        ]);
        return AppExitResponse.exit;
      },
      onDetach: () {
        unawaited(purgeRulePageCaches());
        unawaited(AppDatabase.instance.checkpointWal(truncate: true));
      },
    );
  }

  @visibleForTesting
  static void resetForTesting() {
    _listener?.dispose();
    _listener = null;
    _isCleaning = false;
  }
}
