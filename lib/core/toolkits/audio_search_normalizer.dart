import '../engine/audio_script_source_runner.dart';

/// 音频搜歌结果统一归一化器：确保内置与外部 `audio-search` 提供方输出一致字段契约
class AudioSearchNormalizer {
  AudioSearchNormalizer._();

  static const Set<String> _knownPlatforms = {'kw', 'kg', 'tx', 'wy', 'mg'};

  static Map<String, dynamic>? normalizeItem(
    dynamic raw, {
    String fallbackSourceTag = '',
  }) {
    if (raw is! Map) return null;
    final m = Map<String, dynamic>.from(raw);
    final title = '${m['title'] ?? m['name'] ?? m['song'] ?? ''}'.trim();
    if (title.isEmpty) return null;

    final rawKwRid = '${m['kwRid'] ?? m['MUSICRID'] ?? m['rid'] ?? ''}'.trim();
    final kwRidMatch = RegExp(r'(\d+)').firstMatch(rawKwRid);
    final kwRid = kwRidMatch?.group(1) ?? '';

    final id = '${m['id'] ?? m['songmid'] ?? m['hash'] ?? m['copyrightId'] ?? kwRid}'.trim();
    if (id.isEmpty) return null;

    final rawArtist = '${m['artist'] ?? m['singer'] ?? m['subtitle'] ?? ''}'.trim();
    final rawCover = '${m['cover'] ?? m['pic'] ?? m['picture'] ?? ''}'.trim();
    final rawBadge = '${m['badge'] ?? m['album'] ?? m['quality'] ?? ''}'.trim();

    final explicitTag = '${m['sourceTag'] ?? m['source'] ?? fallbackSourceTag}'.trim().toLowerCase();
    final sourceTag = _knownPlatforms.contains(explicitTag)
        ? explicitTag
        : AudioScriptSourceRunner.inferSourceTag({
            'kwRid': kwRid,
            'hash': m['hash'],
            'songmid': m['songmid'],
            'sourceTag': explicitTag,
          });

    return {
      ...m,
      'id': id,
      'title': title,
      'artist': rawArtist,
      'subtitle': rawArtist.isNotEmpty ? rawArtist : '${m['subtitle'] ?? ''}'.trim(),
      'cover': rawCover,
      'badge': rawBadge,
      'sourceTag': sourceTag,
      if (kwRid.isNotEmpty) 'kwRid': kwRid,
    };
  }

  static List<Map<String, dynamic>> normalizeList(
    dynamic rawList, {
    String fallbackSourceTag = '',
  }) {
    if (rawList is! List) return const [];
    final out = <Map<String, dynamic>>[];
    for (final item in rawList) {
      final norm = normalizeItem(item, fallbackSourceTag: fallbackSourceTag);
      if (norm != null) out.add(norm);
    }
    return out;
  }
}
