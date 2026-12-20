List<Map<String, dynamic>> uniqueMediaRecordsByStableId(dynamic value) {
  final rows = value is List
      ? value
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList()
      : <Map<String, dynamic>>[];
  final seen = <String>{};
  return [
    for (var index = 0; index < rows.length; index++)
      if (seen.add(stableMediaRecordId(rows[index], index))) rows[index]
  ];
}

String stableMediaRecordId(Map<String, dynamic> record, int fallbackIndex) {
  for (final key in ['id', 'key', 'name']) {
    final value = record[key];
    if (value != null && '$value'.trim().isNotEmpty) return '$value';
  }
  return '$fallbackIndex';
}

Map<String, List<String>> mediaFacetDefaultSelections(
    List<Map<String, dynamic>> groups, dynamic configured) {
  final explicit = configured is Map ? configured : const <dynamic, dynamic>{};
  final result = <String, List<String>>{};
  for (var index = 0; index < groups.length; index++) {
    final group = groups[index];
    final id = '${group['id'] ?? index}';
    final options = group['options'] is List
        ? (group['options'] as List).whereType<Map>()
        : const <Map>[];
    final values = explicit.containsKey(id)
        ? (explicit[id] is List
            ? (explicit[id] as List).map((value) => '$value').toSet().toList()
            : <String>[])
        : options
            .where((option) => option['defaultSelected'] == true)
            .map((option) => '${option['id'] ?? option['value'] ?? ''}')
            .where((value) => value.isNotEmpty)
            .toSet()
            .toList();
    if (values.isNotEmpty) result[id] = values;
  }
  return result;
}

({String seasonId, String episodeId}) reconcileMediaSeasonSelection(
  List<Map<String, dynamic>> seasons,
  dynamic selectedSeasonId,
  dynamic selectedEpisodeId, {
  bool preserveEpisodeById = true,
}) {
  final rows = uniqueMediaRecordsByStableId(seasons);
  if (rows.isEmpty) return (seasonId: '', episodeId: '');
  final selectedId = '${selectedSeasonId ?? ''}';
  var selectedIndex = -1;
  for (final entry in rows.indexed) {
    if (stableMediaRecordId(entry.$2, entry.$1) == selectedId) {
      selectedIndex = entry.$1;
      break;
    }
  }
  final seasonIndex = selectedIndex < 0 ? 0 : selectedIndex;
  final season = rows[seasonIndex];
  final seasonId = stableMediaRecordId(season, seasonIndex);
  final episodeId = '${selectedEpisodeId ?? ''}';
  final episodes = uniqueMediaRecordsByStableId(season['episodes']);
  final preserve = preserveEpisodeById &&
      episodeId.isNotEmpty &&
      episodes.indexed
          .any((entry) => stableMediaRecordId(entry.$2, entry.$1) == episodeId);
  return (seasonId: seasonId, episodeId: preserve ? episodeId : '');
}
