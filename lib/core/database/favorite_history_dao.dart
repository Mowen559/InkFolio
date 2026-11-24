import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

/// 收藏、历史足迹、离线下载与搜索记录数据访问对象 (FavoriteHistoryDao)
class FavoriteHistoryDao {
  final Future<Database> Function() _getDb;
  final VoidCallback? onUserDataChanged;

  const FavoriteHistoryDao(this._getDb, {this.onUserDataChanged});

  // ==========================================
  // --- 1. 播放足迹历史 ---
  // ==========================================

  Future<void> recordHistory({
    required String ruleTitle,
    required String seriesTitle,
    required String episodeTitle,
    required String detailUrl,
    required String videoUrl,
    String? picUrl,
    int progress = 0,
    int duration = 0,
  }) async {
    final db = await _getDb();
    if (detailUrl.isNotEmpty) {
      final cleanEp = _cleanTitleText(episodeTitle);
      if (cleanEp.isNotEmpty) {
        await db.delete(
          'hk_history',
          where: 'rule_title = ? AND detail_url = ? AND episode_title = ?',
          whereArgs: [ruleTitle, detailUrl, episodeTitle],
        );
      } else {
        await db.delete(
          'hk_history',
          where: 'rule_title = ? AND detail_url = ?',
          whereArgs: [ruleTitle, detailUrl],
        );
      }
    }
    await db.insert(
      'hk_history',
      {
        'rule_title': ruleTitle,
        'series_title': seriesTitle,
        'episode_title': episodeTitle,
        'detail_url': detailUrl,
        'video_url': videoUrl,
        'pic_url': picUrl,
        'progress': progress,
        'duration': duration,
        'update_time': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    onUserDataChanged?.call();
  }

  /// 兼容别名方法 (小说/漫画/听书历史足迹记录)
  Future<void> addHistory({
    required String ruleTitle,
    required String seriesTitle,
    required String episodeTitle,
    required String detailUrl,
    required String videoUrl,
    String? picUrl,
    int progress = 0,
    int duration = 0,
  }) =>
      recordHistory(
        ruleTitle: ruleTitle,
        seriesTitle: seriesTitle,
        episodeTitle: episodeTitle,
        detailUrl: detailUrl,
        videoUrl: videoUrl,
        picUrl: picUrl,
        progress: progress,
        duration: duration,
      );

  Future<List<Map<String, dynamic>>> getHistoryList({int limit = 50}) async {
    final db = await _getDb();
    return await db.query(
      'hk_history',
      orderBy: 'update_time DESC',
      limit: limit,
    );
  }

  Future<void> clearAllHistory() async {
    final db = await _getDb();
    await db.delete('hk_history');
    onUserDataChanged?.call();
  }

  // ==========================================
  // --- 2. 收藏与书签 ---
  // ==========================================

  Future<void> addFavorite({
    required String id,
    required String ruleTitle,
    required String title,
    required String detailUrl,
    String? picUrl,
  }) async {
    final db = await _getDb();
    await db.insert(
      'hk_favorites',
      {
        'id': id,
        'rule_title': ruleTitle,
        'title': title,
        'detail_url': detailUrl,
        'pic_url': picUrl,
        'create_time': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    onUserDataChanged?.call();
  }

  Future<bool> isFavorite(String id) async {
    final db = await _getDb();
    final maps = await db.query(
      'hk_favorites',
      where: 'id = ?',
      whereArgs: [id],
    );
    return maps.isNotEmpty;
  }

  Future<void> removeFavorite(String id) async {
    final db = await _getDb();
    await db.delete(
      'hk_favorites',
      where: 'id = ?',
      whereArgs: [id],
    );
    onUserDataChanged?.call();
  }

  Future<List<Map<String, dynamic>>> getAllFavorites() async {
    final db = await _getDb();
    return await db.query('hk_favorites', orderBy: 'create_time DESC');
  }

  // ==========================================
  // --- 3. 视频断点续播查询 ---
  // ==========================================

  Future<int?> getPlaybackProgress(
    String videoUrl, {
    String? detailUrl,
    String? episodeTitle,
  }) async {
    final db = await _getDb();
    final hasEp = episodeTitle != null && episodeTitle.trim().isNotEmpty;

    // 1. 若明确指定了选集标题，必须严格且仅匹配该选集（防止跨集串台，未看的新集必须从 0 开始）
    if (hasEp) {
      final cleanTarget = _cleanTitleText(episodeTitle);
      if (detailUrl != null && detailUrl.isNotEmpty) {
        final res = await db.query(
          'hk_history',
          columns: ['progress', 'duration', 'episode_title'],
          where: 'detail_url = ?',
          whereArgs: [detailUrl],
          orderBy: 'update_time DESC',
        );
        for (final row in res) {
          final rowEp = row['episode_title']?.toString() ?? '';
          if (rowEp == episodeTitle || _cleanTitleText(rowEp) == cleanTarget) {
            final p = row['progress'] as int?;
            if (p != null && p > 3) return p;
          }
        }
      }

      // 若 detailUrl 未命中，且 videoUrl 为真实独立视频直链（非通用解析脚本），精准匹配
      if (videoUrl.isNotEmpty && !videoUrl.contains('@lazyRule=') && !videoUrl.contains('lazyRule=')) {
        final res = await db.query(
          'hk_history',
          columns: ['progress', 'duration', 'episode_title'],
          where: 'video_url = ?',
          whereArgs: [videoUrl],
          orderBy: 'update_time DESC',
          limit: 1,
        );
        if (res.isNotEmpty) {
          final rowEp = res.first['episode_title']?.toString() ?? '';
          if (rowEp.isEmpty || rowEp == episodeTitle || _cleanTitleText(rowEp) == cleanTarget) {
            final p = res.first['progress'] as int?;
            if (p != null && p > 3) return p;
          }
        }
      }

      // 指定了选集但当前集无记录，严格返回 null（从 0 开始，严禁继承其它集进度）
      return null;
    }

    // 2. 单体电影或未分集媒体（无 episodeTitle）：依 videoUrl 或 detailUrl 恢复
    if (videoUrl.isNotEmpty) {
      final res = await db.query(
        'hk_history',
        columns: ['progress', 'duration'],
        where: 'video_url = ?',
        whereArgs: [videoUrl],
        orderBy: 'update_time DESC',
        limit: 1,
      );
      if (res.isNotEmpty) {
        final p = res.first['progress'] as int?;
        if (p != null && p > 3) return p;
      }
    }

    if (detailUrl != null && detailUrl.isNotEmpty) {
      final res = await db.query(
        'hk_history',
        columns: ['progress', 'duration'],
        where: 'detail_url = ?',
        whereArgs: [detailUrl],
        orderBy: 'update_time DESC',
        limit: 1,
      );
      if (res.isNotEmpty) {
        final p = res.first['progress'] as int?;
        if (p != null && p > 3) return p;
      }
    }
    return null;
  }

  static String _cleanTitleText(String text) {
    return text
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAll('“', '')
        .replaceAll('”', '')
        .replaceAll('"', '')
        .trim();
  }

  // ==========================================
  // --- 4. 离线缓存下载 (hk_downloads) ---
  // ==========================================

  Future<void> insertDownload(Map<String, dynamic> download) async {
    final db = await _getDb();
    await db.insert(
      'hk_downloads',
      download,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> updateDownloadProgress(
    String id,
    double progress,
    String status, {
    String? localPath,
  }) async {
    final db = await _getDb();
    final Map<String, dynamic> values = {
      'progress': progress,
      'status': status,
    };
    if (localPath != null) {
      values['local_path'] = localPath;
    }
    await db.update(
      'hk_downloads',
      values,
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> updateDownloadStatus(String id, String status) async {
    final db = await _getDb();
    await db.update(
      'hk_downloads',
      {'status': status},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<List<Map<String, dynamic>>> getAllDownloads() async {
    final db = await _getDb();
    return await db.query(
      'hk_downloads',
      orderBy: 'create_time DESC',
    );
  }

  Future<Map<String, dynamic>?> getDownloadById(String id) async {
    final db = await _getDb();
    final res = await db.query(
      'hk_downloads',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (res.isNotEmpty) return res.first;
    return null;
  }

  Future<List<Map<String, dynamic>>> getDownloadsBySeries(
    String ruleTitle,
    String seriesTitle,
  ) async {
    final db = await _getDb();
    return await db.query(
      'hk_downloads',
      where: 'rule_title = ? AND series_title = ?',
      whereArgs: [ruleTitle, seriesTitle],
      orderBy: 'create_time ASC',
    );
  }

  Future<void> deleteDownload(String id) async {
    final db = await _getDb();
    await db.delete(
      'hk_downloads',
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> clearCompletedDownloads() async {
    final db = await _getDb();
    await db.delete(
      'hk_downloads',
      where: 'status = ?',
      whereArgs: ['completed'],
    );
  }

  // ==========================================
  // --- 5. 搜索历史足迹持久化 ---
  // ==========================================

  Future<void> addSearchHistory(String keyword) async {
    final clean = keyword.trim();
    if (clean.isEmpty) return;
    final db = await _getDb();
    await db.insert(
      'hk_search_history',
      {
        'keyword': clean,
        'search_time': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<String>> getSearchHistory({int limit = 25}) async {
    final db = await _getDb();
    final res = await db.query(
      'hk_search_history',
      orderBy: 'search_time DESC',
      limit: limit,
    );
    return res.map((e) => e['keyword'] as String).toList();
  }

  Future<void> clearSearchHistory() async {
    final db = await _getDb();
    await db.delete('hk_search_history');
  }

  Future<void> removeSearchHistory(String keyword) async {
    final db = await _getDb();
    await db.delete(
      'hk_search_history',
      where: 'keyword = ?',
      whereArgs: [keyword],
    );
  }
}
