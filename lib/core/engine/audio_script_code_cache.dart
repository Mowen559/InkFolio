import 'package:dio/dio.dart';
import '../toolkits/toolkit_models.dart';

/// 音频脚本单次解析失败分类（用于熔断器区分「单曲未命中」与「源级故障」）
enum AudioScriptFailureKind {
  none,
  unsupportedPlatform,
  trackMiss,
  sourceError,
}

/// 候选平台与对应歌曲 ID
typedef AudioPlatformTarget = ({String sourceTag, String songId});

/// 远程脚本源码短缓存与多平台路由裁剪助手
class AudioScriptCodeCache {
  AudioScriptCodeCache._();

  static const Duration ttl = Duration(minutes: 15);
  static const int maxEntries = 32;
  static const Duration remoteFetchTimeout = Duration(seconds: 6);

  static final Map<String, ({String sourceId, String code, int expiresAtMs})> _cache = {};

  static void clear() => _cache.clear();

  static int invalidateBySourceId(String sourceId) {
    final clean = sourceId.trim();
    if (clean.isEmpty) return 0;
    final keys = _cache.entries
        .where((e) => e.value.sourceId == clean)
        .map((e) => e.key)
        .toList();
    for (final k in keys) {
      _cache.remove(k);
    }
    return keys.length;
  }

  static int get length => _cache.length;

  /// 加载脚本源码：优先内联 `scriptCode`，其次读取宿主覆写 `effectiveUrl` 并带 15 分钟内存缓存
  static Future<String> loadScriptCode(ToolkitResourceEntry entry, Dio dio) async {
    if (entry.scriptCode.trim().isNotEmpty) return entry.scriptCode;
    final url = entry.effectiveUrl.trim();
    if (!url.startsWith('http://') && !url.startsWith('https://')) return '';

    final key = '${entry.id}|$url';
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final hit = _cache[key];
    if (hit != null) {
      if (hit.expiresAtMs > nowMs) return hit.code;
      _cache.remove(key);
    }

    try {
      final resp = await dio
          .get<String>(
            url,
            options: Options(responseType: ResponseType.plain, validateStatus: (_) => true),
          )
          .timeout(remoteFetchTimeout);
      if (resp.statusCode == 200 && (resp.data?.trim().isNotEmpty ?? false)) {
        final code = resp.data!;
        if (_cache.length >= maxEntries) {
          _cache.remove(_cache.keys.first);
        }
        _cache[key] = (
          sourceId: entry.id,
          code: code,
          expiresAtMs: nowMs + ttl.inMilliseconds,
        );
        return code;
      }
    } catch (_) {}
    return '';
  }

  /// 生成单曲有序候选平台目标列表（主平台优先，其后保留歌曲已携带的其他平台备用 ID）
  static List<AudioPlatformTarget> buildCandidateTargets(
    Map<String, dynamic> params, {
    required String Function(Map<String, dynamic>) inferPrimaryTag,
  }) {
    final targets = <AudioPlatformTarget>[];
    final seen = <String>{};

    void addTarget(String tag, String id) {
      final t = tag.trim().toLowerCase();
      final i = id.trim();
      if (t.isEmpty || i.isEmpty) return;
      if (seen.add('$t|$i')) targets.add((sourceTag: t, songId: i));
    }

    final primaryTag = inferPrimaryTag(params);
    final rawId = '${params['songId'] ?? params['id'] ?? ''}'.trim();
    final kwRid = '${params['kwRid'] ?? ''}'.trim();
    final hash = '${params['hash'] ?? ''}'.trim();
    final songmid = '${params['songmid'] ?? ''}'.trim();
    final copyrightId = '${params['copyrightId'] ?? ''}'.trim();

    final primaryId = switch (primaryTag) {
      'kw' => kwRid.isNotEmpty ? kwRid : rawId,
      'kg' => hash.isNotEmpty ? hash : rawId,
      'tx' => songmid.isNotEmpty ? songmid : rawId,
      'mg' => copyrightId.isNotEmpty ? copyrightId : rawId,
      _ => rawId.isNotEmpty ? rawId : (kwRid.isNotEmpty ? kwRid : (hash.isNotEmpty ? hash : songmid)),
    };
    addTarget(primaryTag, primaryId);
    if (kwRid.isNotEmpty) addTarget('kw', kwRid);
    if (hash.isNotEmpty) addTarget('kg', hash);
    if (songmid.isNotEmpty) addTarget('tx', songmid);
    if (copyrightId.isNotEmpty) addTarget('mg', copyrightId);
    return targets;
  }

  /// 根据脚本实时 `inited.sources` 判断目标平台是否显式受支持（未上报 sources 时默认放行）
  static bool supportsTargetInSources(
    Map<String, dynamic>? initedSources,
    String sourceTag,
    String action,
  ) {
    if (initedSources == null || initedSources.isEmpty) return true;
    final tag = sourceTag.trim().toLowerCase();
    final entry = initedSources[tag];
    if (entry == null) return false;
    if (entry is Map && entry['actions'] is List) {
      final actions = (entry['actions'] as List).map((e) => '$e'.trim()).where((s) => s.isNotEmpty).toList();
      if (actions.isNotEmpty && !actions.contains(action)) return false;
    }
    return true;
  }

  /// 读取某平台在 `inited.sources` 中声明的专属音质列表
  static List<String> platformQualitiesOf(
    Map<String, dynamic>? initedSources,
    String sourceTag,
    List<String> fallbackQualities,
  ) {
    final entry = initedSources?[sourceTag.trim().toLowerCase()];
    if (entry is Map && entry['qualitys'] is List) {
      final list = (entry['qualitys'] as List).map((e) => '$e'.trim()).where((s) => s.isNotEmpty).toList();
      if (list.isNotEmpty) return list;
    }
    return fallbackQualities;
  }
}
