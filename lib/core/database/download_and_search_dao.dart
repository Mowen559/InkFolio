import 'package:sqflite/sqflite.dart';

/// 离线下载记录与搜索历史足迹 (hk_downloads / hk_search_history) 数据访问对象
class DownloadAndSearchDao {
  final Future<Database> Function() _getDb;

  const DownloadAndSearchDao(this._getDb);

  // ==========================================
  // --- 1. 离线缓存下载 (hk_downloads) ---
  // ==========================================

  Future<void> insertDownload(Map<String, dynamic> download) async {
    final db = await _getDb();
    await db.insert('hk_downloads', download, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> updateDownloadProgress(
    String id,
    double progress,
    String status, {
    String? localPath,
  }) async {
    final db = await _getDb();
    final values = <String, dynamic>{
      'progress': progress,
      'status': status,
      if (localPath != null) 'local_path': localPath,
    };
    await db.update('hk_downloads', values, where: 'id = ?', whereArgs: [id]);
  }

  Future<void> updateDownloadStatus(String id, String status) async {
    final db = await _getDb();
    await db.update('hk_downloads', {'status': status}, where: 'id = ?', whereArgs: [id]);
  }

  Future<List<Map<String, dynamic>>> getAllDownloads() async {
    final db = await _getDb();
    return await db.query('hk_downloads', orderBy: 'create_time DESC');
  }

  Future<Map<String, dynamic>?> getDownloadById(String id) async {
    final db = await _getDb();
    final res = await db.query('hk_downloads', where: 'id = ?', whereArgs: [id], limit: 1);
    return res.isNotEmpty ? res.first : null;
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
    await db.delete('hk_downloads', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> clearCompletedDownloads() async {
    final db = await _getDb();
    await db.delete('hk_downloads', where: 'status = ?', whereArgs: ['completed']);
  }

  // ==========================================
  // --- 2. 搜索历史足迹 (hk_search_history) ---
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
    await db.delete('hk_search_history', where: 'keyword = ?', whereArgs: [keyword]);
  }
}
