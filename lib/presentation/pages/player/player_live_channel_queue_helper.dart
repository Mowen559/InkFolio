import 'dart:convert';

import '../../../core/toolkits/yingke_live_state_store.dart';

class PlayerLiveChannelQueueHelper {
  PlayerLiveChannelQueueHelper._();

  static Map<String, dynamic> itemFor(dynamic episode) {
    if (episode is! Map) return const {};
    try {
      final parsed = jsonDecode('${episode['dslItem'] ?? ''}');
      return parsed is Map ? Map<String, dynamic>.from(parsed) : const {};
    } catch (_) {
      return const {};
    }
  }

  static String groupFor(dynamic episode) => '${itemFor(episode)['group'] ?? ''}'.trim();

  static List<String> groupsFor(List<dynamic> episodes) => {
        for (final episode in episodes)
          if (groupFor(episode).isNotEmpty) groupFor(episode),
      }.toList();

  static List<int> visibleIndices(List<dynamic> episodes, String keyword, String group) {
    final query = keyword.trim().toLowerCase();
    return [
      for (var index = 0; index < episodes.length; index++)
        if ((group.isEmpty || groupFor(episodes[index]) == group) &&
            (query.isEmpty || '${itemFor(episodes[index])['title'] ?? episodes[index]['title'] ?? ''}'.toLowerCase().contains(query)))
          index,
    ];
  }

  static int adjacentIndex(List<dynamic>? episodes, int currentIndex, int direction) {
    if (episodes == null || currentIndex < 0 || currentIndex >= episodes.length || direction == 0) return -1;
    final group = groupFor(episodes[currentIndex]);
    final sequence = [
      for (var index = 0; index < episodes.length; index++)
        if (group.isEmpty || groupFor(episodes[index]) == group) index,
    ];
    final position = sequence.indexOf(currentIndex) + direction.sign.toInt();
    return position >= 0 && position < sequence.length ? sequence[position] : -1;
  }

  static Future<void> recordSuccessfulStart(
    Map<String, dynamic>? detailExtra,
    List<dynamic>? episodes,
    int index,
  ) async {
    if (detailExtra?['__isLiveChannelQueue'] != true || episodes == null || index < 0 || index >= episodes.length) return;
    final appId = '${detailExtra?['__dslAppId'] ?? ''}'.trim();
    final item = itemFor(episodes[index]);
    final sourceId = '${item['sourceId'] ?? ''}'.trim();
    final channelKey = '${item['channelKey'] ?? ''}'.trim();
    if (appId.isEmpty || sourceId.isEmpty || channelKey.isEmpty) return;
    final record = {
      'sourceId': sourceId,
      'channelKey': channelKey,
      'title': '${item['title'] ?? ''}',
      'group': '${item['group'] ?? ''}',
    };
    try {
      await YingkeLiveStateStore.setSelection(appId, sourceId: sourceId, group: '${item['group'] ?? ''}', channelKey: channelKey);
      await YingkeLiveStateStore.recordWatched(appId, record);
    } catch (_) {}
  }
}
