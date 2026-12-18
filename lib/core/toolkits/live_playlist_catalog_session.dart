enum LivePlaylistLoadPhase { idle, loading, ready, empty, failed }

class LivePlaylistSnapshot {
  final LivePlaylistLoadPhase phase;
  final List<Map<String, dynamic>> channels;
  final String error;
  final int updatedAtMs;

  const LivePlaylistSnapshot({
    this.phase = LivePlaylistLoadPhase.idle,
    this.channels = const [],
    this.error = '',
    this.updatedAtMs = 0,
  });
}

/// Keeps one parsed channel snapshot per source for the current app session.
class LivePlaylistCatalogSession {
  final Map<String, LivePlaylistSnapshot> _snapshots = {};
  final Map<String, Future<List<Map<String, dynamic>>>> _inFlight = {};

  LivePlaylistSnapshot snapshotFor(String sourceId) =>
      _snapshots[sourceId] ?? const LivePlaylistSnapshot();

  Future<List<Map<String, dynamic>>> load({
    required String sourceId,
    required Future<List<Map<String, dynamic>>> Function() fetch,
    List<Map<String, dynamic>> cachedChannels = const [],
    String cachedStatus = '',
    int cachedAtMs = 0,
    bool force = false,
  }) async {
    final id = sourceId.trim();
    if (id.isEmpty) throw ArgumentError.value(sourceId, 'sourceId');
    final active = _inFlight[id];
    if (active != null) {
      if (!force) return active;
      try {
        await active;
      } catch (_) {}
    }

    final previous = snapshotFor(id);
    if (!force && previous.phase == LivePlaylistLoadPhase.ready) {
      return previous.channels;
    }
    if (!force && previous.phase == LivePlaylistLoadPhase.empty) {
      return previous.channels;
    }
    final storedPhase = _storedPhase(cachedStatus, cachedChannels);
    if (!force &&
        previous.phase == LivePlaylistLoadPhase.idle &&
        storedPhase != null) {
      final restored = LivePlaylistSnapshot(
        phase: storedPhase,
        channels: List<Map<String, dynamic>>.unmodifiable(cachedChannels),
        updatedAtMs: cachedAtMs,
      );
      _snapshots[id] = restored;
      return restored.channels;
    }

    _snapshots[id] = LivePlaylistSnapshot(
      phase: LivePlaylistLoadPhase.loading,
      channels:
          previous.channels.isNotEmpty ? previous.channels : cachedChannels,
      updatedAtMs: previous.updatedAtMs,
    );
    final pending = _fetch(id, fetch, previous, cachedChannels);
    _inFlight[id] = pending;
    try {
      return await pending;
    } finally {
      if (identical(_inFlight[id], pending)) _inFlight.remove(id);
    }
  }

  Future<List<Map<String, dynamic>>> _fetch(
    String sourceId,
    Future<List<Map<String, dynamic>>> Function() fetch,
    LivePlaylistSnapshot previous,
    List<Map<String, dynamic>> cachedChannels,
  ) async {
    try {
      final channels = await fetch();
      final stableChannels = channels
          .map((channel) => Map<String, dynamic>.unmodifiable(channel))
          .toList(growable: false);
      _snapshots[sourceId] = LivePlaylistSnapshot(
        phase: stableChannels.isEmpty
            ? LivePlaylistLoadPhase.empty
            : LivePlaylistLoadPhase.ready,
        channels: stableChannels,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      return stableChannels;
    } catch (error) {
      _snapshots[sourceId] = LivePlaylistSnapshot(
        phase: LivePlaylistLoadPhase.failed,
        channels:
            previous.channels.isNotEmpty ? previous.channels : cachedChannels,
        error: '$error',
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      rethrow;
    }
  }

  List<Map<String, dynamic>> filtered({
    required String sourceId,
    String group = '',
    String keyword = '',
  }) {
    final normalized = keyword.trim().toLowerCase();
    return snapshotFor(sourceId).channels.where((channel) {
      if (group.isNotEmpty && '${channel['group'] ?? ''}' != group) {
        return false;
      }
      if (normalized.isNotEmpty &&
          !'${channel['title'] ?? ''}'.toLowerCase().contains(normalized)) {
        return false;
      }
      return true;
    }).toList(growable: false);
  }

  void clear([String? sourceId]) {
    if (sourceId == null) {
      _snapshots.clear();
      _inFlight.clear();
      return;
    }
    _snapshots.remove(sourceId);
    _inFlight.remove(sourceId);
  }

  static LivePlaylistLoadPhase? _storedPhase(
    String status,
    List<Map<String, dynamic>> channels,
  ) {
    if (status == 'ready' || channels.isNotEmpty) {
      return LivePlaylistLoadPhase.ready;
    }
    if (status == 'empty') return LivePlaylistLoadPhase.empty;
    return null;
  }
}
