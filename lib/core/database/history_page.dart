/// Stable newest-first cursor for `hk_history`.
class HistoryCursor {
  final int? updateTime;
  final int id;
  final bool nullBucket;

  const HistoryCursor({
    required this.updateTime,
    required this.id,
    this.nullBucket = false,
  });
}

/// One bounded history slice. The cursor points at the last returned row.
class HistoryPage {
  final List<Map<String, dynamic>> items;
  final HistoryCursor? nextCursor;
  final bool hasMore;

  const HistoryPage({
    required this.items,
    required this.nextCursor,
    required this.hasMore,
  });

  static const empty = HistoryPage(items: [], nextCursor: null, hasMore: false);
}
