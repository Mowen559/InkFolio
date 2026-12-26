import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// TVBox / 猫源标准多样式类型枚举
enum TvboxStyleType { rect, oval, list, full, text }

/// 用户本机布局覆盖模式
enum TvboxPrefMode { auto, posterV, posterH, list, text }

/// 密度档位
enum TvboxDensity { compact, normal, relaxed }

@immutable
class TvboxStyleSpec {
  final TvboxStyleType type;
  final double ratio;

  const TvboxStyleSpec({required this.type, required this.ratio});

  @override
  bool operator ==(Object other) =>
      other is TvboxStyleSpec && other.type == type && (other.ratio - ratio).abs() < 0.001;

  @override
  int get hashCode => Object.hash(type, (ratio * 100).round());
}

@immutable
class TvboxStylePref {
  final TvboxPrefMode mode;
  final TvboxDensity density;
  final bool showBadge;
  final bool showSubtitle;

  const TvboxStylePref({
    this.mode = TvboxPrefMode.auto,
    this.density = TvboxDensity.normal,
    this.showBadge = true,
    this.showSubtitle = true,
  });

  TvboxStylePref copyWith({
    TvboxPrefMode? mode,
    TvboxDensity? density,
    bool? showBadge,
    bool? showSubtitle,
  }) =>
      TvboxStylePref(
        mode: mode ?? this.mode,
        density: density ?? this.density,
        showBadge: showBadge ?? this.showBadge,
        showSubtitle: showSubtitle ?? this.showSubtitle,
      );

  Map<String, dynamic> toJson() => {
        'mode': mode.name,
        'density': density.name,
        'showBadge': showBadge,
        'showSubtitle': showSubtitle,
      };

  factory TvboxStylePref.fromJson(Map<String, dynamic> json) {
    TvboxPrefMode parseMode(dynamic v) => TvboxPrefMode.values.firstWhere(
          (e) => e.name == '$v',
          orElse: () => TvboxPrefMode.auto,
        );
    TvboxDensity parseDensity(dynamic v) => TvboxDensity.values.firstWhere(
          (e) => e.name == '$v',
          orElse: () => TvboxDensity.normal,
        );
    return TvboxStylePref(
      mode: parseMode(json['mode']),
      density: parseDensity(json['density']),
      showBadge: json['showBadge'] != false,
      showSubtitle: json['showSubtitle'] != false,
    );
  }
}

@immutable
class TvboxStyleSegment<T> {
  final TvboxStyleType type;
  final double ratio;
  final List<T> items;

  const TvboxStyleSegment({required this.type, required this.ratio, required this.items});
}

@immutable
class TvboxFolderFrame {
  final String id;
  final String title;
  final String categoryId;

  const TvboxFolderFrame({required this.id, required this.title, this.categoryId = ''});
}

@immutable
class TvboxPaginationState {
  final int page;
  final int pageCount;
  final int limit;
  final int total;
  final bool hasMore;

  const TvboxPaginationState({
    required this.page,
    required this.pageCount,
    required this.limit,
    required this.total,
    required this.hasMore,
  });
}

class TvboxStyleHelper {
  TvboxStyleHelper._();

  static const int maxFolderDepth = 16;

  static double defaultRatio(TvboxStyleType type) => switch (type) {
        TvboxStyleType.oval => 1.0,
        TvboxStyleType.full => 1.78,
        _ => 0.75,
      };

  static double clampRatio(dynamic raw, TvboxStyleType type) {
    final val = raw is num ? raw.toDouble() : double.tryParse('${raw ?? ''}');
    if (val == null || val.isNaN || val.isInfinite || val <= 0) {
      return defaultRatio(type);
    }
    return val.clamp(0.5, 2.5);
  }

  static (TvboxStyleType?, double?) _parseRaw(dynamic raw) {
    if (raw is! Map) return (null, null);
    final rawType = '${raw['type'] ?? ''}'.trim().toLowerCase();
    TvboxStyleType? type;
    for (final e in TvboxStyleType.values) {
      if (e.name == rawType) {
        type = e;
        break;
      }
    }
    final hasRatio = raw['ratio'] != null && '${raw['ratio']}'.trim().isNotEmpty;
    final ratio = hasRatio ? clampRatio(raw['ratio'], type ?? TvboxStyleType.rect) : null;
    return (type, ratio);
  }

  /// 优先级：用户本机偏好(mode != auto) > DSL styleTemplates > 源四级(vod > class > result > site) > 默认 rect(0.75)
  static TvboxStyleSpec resolveTvboxStyle({
    TvboxStylePref? userPref,
    dynamic dslTemplateStyle,
    dynamic vodStyle,
    dynamic classStyle,
    dynamic resultStyle,
    dynamic siteStyle,
  }) {
    if (userPref != null && userPref.mode != TvboxPrefMode.auto) {
      return switch (userPref.mode) {
        TvboxPrefMode.posterV => const TvboxStyleSpec(type: TvboxStyleType.rect, ratio: 0.75),
        TvboxPrefMode.posterH => const TvboxStyleSpec(type: TvboxStyleType.rect, ratio: 1.5),
        TvboxPrefMode.list => const TvboxStyleSpec(type: TvboxStyleType.list, ratio: 1.5),
        TvboxPrefMode.text => const TvboxStyleSpec(type: TvboxStyleType.text, ratio: 1.0),
        TvboxPrefMode.auto => const TvboxStyleSpec(type: TvboxStyleType.rect, ratio: 0.75),
      };
    }
    TvboxStyleType? resolvedType;
    double? resolvedRatio;
    for (final candidate in [dslTemplateStyle, vodStyle, classStyle, resultStyle, siteStyle]) {
      final (t, r) = _parseRaw(candidate);
      if (resolvedType == null && t != null) resolvedType = t;
      if (resolvedRatio == null && r != null) resolvedRatio = r;
      if (resolvedType != null && resolvedRatio != null) break;
    }
    final finalType = resolvedType ?? TvboxStyleType.rect;
    return TvboxStyleSpec(
      type: finalType,
      ratio: resolvedRatio != null ? clampRatio(resolvedRatio, finalType) : defaultRatio(finalType),
    );
  }

  static List<TvboxStyleSegment<T>> segmentItemsByStyle<T>(
    List<T> items,
    TvboxStyleSpec Function(T item, int index) getStyle,
  ) {
    final segments = <TvboxStyleSegment<T>>[];
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final spec = getStyle(item, i);
      final prev = segments.isNotEmpty ? segments.last : null;
      final canMerge = prev != null &&
          prev.type == spec.type &&
          (spec.type == TvboxStyleType.full ||
              spec.type == TvboxStyleType.list ||
              (prev.ratio - spec.ratio).abs() < 0.05);
      if (canMerge) {
        prev.items.add(item);
      } else {
        segments.add(TvboxStyleSegment(type: spec.type, ratio: spec.ratio, items: [item]));
      }
    }
    return segments;
  }

  static TvboxPaginationState evaluatePagination(
    Map<String, dynamic>? rawMeta,
    List<Map<String, dynamic>> pageItems, {
    Set<String> prevIds = const {},
  }) {
    int toInt(dynamic v, int fb) => int.tryParse('${v ?? ''}') ?? fb;
    final page = toInt(rawMeta?['page'], 1).clamp(1, 999999);
    final pageCount = toInt(rawMeta?['pagecount'] ?? rawMeta?['pageCount'], 0);
    final limit = toInt(rawMeta?['limit'], pageItems.length);
    final total = toInt(rawMeta?['total'], 0);
    if (pageItems.isEmpty) {
      return TvboxPaginationState(page: page, pageCount: pageCount, limit: limit, total: total, hasMore: false);
    }
    final curIds = pageItems.map((e) => '${e['id'] ?? e['vod_id'] ?? ''}').where((s) => s.isNotEmpty).toList();
    final allDup = prevIds.isNotEmpty && curIds.isNotEmpty && curIds.every(prevIds.contains);
    final done = allDup || (pageCount > 0 && page >= pageCount);
    return TvboxPaginationState(page: page, pageCount: pageCount, limit: limit, total: total, hasMore: !done);
  }

  static (bool ok, String? reason) canPushFolder(List<TvboxFolderFrame> stack, String nextId) {
    if (nextId.trim().isEmpty) return (false, '目录标识为空');
    if (stack.length >= maxFolderDepth) return (false, '超出最大目录层级 ($maxFolderDepth)');
    if (stack.any((f) => f.id == nextId)) return (false, '检测到循环目录');
    return (true, null);
  }

  /// 本机偏好键（按设备形态 × 单源 > __global__），严格不同步云端/WebDAV。
  static String prefKey(String formFactor, {String? sourceId}) {
    final scope = (sourceId != null && sourceId.trim().isNotEmpty) ? sourceId.trim() : '__global__';
    return 'tvbox_style_pref:$formFactor:$scope';
  }

  static Future<File> _prefFile() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}${Platform.pathSeparator}tvbox_style_prefs.json');
  }

  static Future<Map<String, dynamic>> _readAllPrefs() async {
    try {
      final f = await _prefFile();
      if (!await f.exists()) return {};
      final raw = jsonDecode(await f.readAsString());
      if (raw is Map<String, dynamic>) return raw;
    } catch (_) {}
    return {};
  }

  static Future<TvboxStylePref> loadPref(String formFactor, {String? sourceId}) async {
    final all = await _readAllPrefs();
    final specific = sourceId != null ? all[prefKey(formFactor, sourceId: sourceId)] : null;
    final raw = specific ?? all[prefKey(formFactor)];
    if (raw is Map<String, dynamic>) return TvboxStylePref.fromJson(raw);
    if (raw is Map) return TvboxStylePref.fromJson(Map<String, dynamic>.from(raw));
    return const TvboxStylePref();
  }

  static Future<void> savePref(String formFactor, TvboxStylePref? pref, {String? sourceId}) async {
    final all = await _readAllPrefs();
    final key = prefKey(formFactor, sourceId: sourceId);
    if (pref == null) {
      all.remove(key);
    } else {
      all[key] = pref.toJson();
    }
    final f = await _prefFile();
    await f.parent.create(recursive: true);
    await f.writeAsString(jsonEncode(all));
  }
}
