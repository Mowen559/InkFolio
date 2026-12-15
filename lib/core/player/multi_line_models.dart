import 'dart:convert';
import '../../domain/models/rule_item.dart';

/// 单个选集线路来源实体
class AggregatedLineSource {
  final String name;
  final String url;
  final RuleItem rawItem;

  const AggregatedLineSource({
    required this.name,
    required this.url,
    required this.rawItem,
  });

  Map<String, String> toJson() => {
    'name': name,
    'url': url,
  };
}

/// 具有多线路备选的收敛剧集实体
class FusedEpisodeItem {
  final int episodeIndex;
  final String episodeKey;
  final String displayTitle;
  final String primaryUrl;
  final RuleItem primaryItem;
  final List<RuleItem> backupSources;
  final List<AggregatedLineSource> sources;

  FusedEpisodeItem({
    required this.episodeIndex,
    required this.episodeKey,
    required this.displayTitle,
    required this.primaryUrl,
    required this.primaryItem,
    this.backupSources = const [],
    this.sources = const [],
  });

  int get lineCount => sources.isNotEmpty ? sources.length : (1 + backupSources.length);

  /// 转换为多线路融合播放载荷 (JSON {"urls":[...],"names":[...]})
  String toFusedPlaybackPayload() {
    if (sources.isEmpty) {
      if (backupSources.isEmpty) return primaryUrl;
      final urls = <String>[primaryUrl];
      final names = <String>['默认线路'];
      for (int i = 0; i < backupSources.length; i++) {
        final u = (backupSources[i].url ?? '').trim();
        if (u.isNotEmpty) {
          urls.add(u);
          names.add('线路 ${i + 2}');
        }
      }
      return jsonEncode({'urls': urls, 'names': names});
    }

    if (sources.length == 1) return sources.first.url;

    final urls = <String>[];
    final names = <String>[];
    for (final s in sources) {
      final u = s.url.trim();
      if (u.isNotEmpty && !urls.contains(u)) {
        urls.add(u);
        names.add(s.name);
      }
    }

    if (urls.length <= 1) return urls.isNotEmpty ? urls.first : primaryUrl;
    return jsonEncode({'urls': urls, 'names': names});
  }
}
