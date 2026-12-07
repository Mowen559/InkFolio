import '../database/app_database.dart';
import 'dsl_detail_uri_codec.dart';

/// DSL 收藏与播放历史当前小程序归属筛选工具
class DslAppScopeFilter {
  DslAppScopeFilter._();

  static const Set<String> _globalHubAppIds = {
    'biecuile-shell-template',
    'music-streaming-hub',
    'video-cinema-hub',
    'audiobook-podcast-hub',
    'manga-gallery-hub',
    'novel-reader-hub',
    'utility-toolbox-hub',
  };

  static bool isGlobalHubApp(String? hostAppId) {
    final id = (hostAppId ?? '').trim();
    if (id.isEmpty) return true;
    return _globalHubAppIds.contains(id) || id.startsWith('toolkit-');
  }

  static bool isCurrentAppOnly(Map<String, dynamic> step, {String? hostAppId}) {
    final scope = '${step['scope'] ?? ''}'.trim().toLowerCase();
    if (scope == 'all' || scope == 'global' || step['currentAppOnly'] == false) return false;
    if (scope == 'app' || scope == 'current' || scope == 'self' || step['currentAppOnly'] == true) {
      return true;
    }
    return !isGlobalHubApp(hostAppId);
  }

  static bool isFavoriteOwnedByApp(
    Map<String, dynamic> row, {
    required String hostAppId,
    String? appName,
  }) {
    final cleanAppId = hostAppId.trim();
    final cleanAppName = (appName ?? '').trim();
    final rawId = '${row['id'] ?? ''}'.trim();
    final rawDetail = '${row['detail_url'] ?? ''}'.trim();
    final ruleTitle = '${row['rule_title'] ?? ''}'.trim();
    final prefix = '${DslDetailUriCodec.scheme}://$cleanAppId/';
    if (cleanAppId.isNotEmpty && (rawId.startsWith(prefix) || rawDetail.startsWith(prefix))) {
      return true;
    }
    return cleanAppName.isNotEmpty && ruleTitle == cleanAppName;
  }

  static Future<void> clearScopedFavorites(String appId, {String? appName}) async {
    final rows = await AppDatabase.instance.getAllFavorites();
    for (final r in rows) {
      if (isFavoriteOwnedByApp(r, hostAppId: appId, appName: appName)) {
        await AppDatabase.instance.removeFavorite('${r['id'] ?? ''}'.trim());
      }
    }
  }

  static Future<void> clearScopedHistory(String appId, {String? appName}) async {
    final rows = await AppDatabase.instance.getHistoryList(limit: 200);
    for (final r in rows) {
      if (isHistoryOwnedByApp(r, hostAppId: appId, appName: appName)) {
        await AppDatabase.instance.removeHistoryEntry(
          rowId: int.tryParse('${r['id'] ?? ''}'),
          detailUrl: '${r['detail_url'] ?? ''}'.trim(),
          title: '${r['series_title'] ?? ''}'.trim(),
        );
      }
    }
  }

  static bool isHistoryOwnedByApp(
    Map<String, dynamic> row, {
    required String hostAppId,
    String? appName,
  }) {
    final cleanAppId = hostAppId.trim();
    final cleanAppName = (appName ?? '').trim();
    final rawDetail = '${row['detail_url'] ?? ''}'.trim();
    final extraStr = '${row['extra_json'] ?? ''}'.trim();
    final sourceUrl = '${row['source_url'] ?? ''}'.trim();
    final ruleTitle = '${row['rule_title'] ?? ''}'.trim();
    final prefix = '${DslDetailUriCodec.scheme}://$cleanAppId/';
    if (cleanAppId.isNotEmpty &&
        (rawDetail.startsWith(prefix) ||
            extraStr.contains(cleanAppId) ||
            sourceUrl.contains('"appId":"$cleanAppId"'))) {
      return true;
    }
    if (cleanAppName.isNotEmpty && ruleTitle == cleanAppName) {
      return true;
    }
    return false;
  }
}
