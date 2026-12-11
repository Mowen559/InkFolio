import 'dart:convert';
import 'package:flutter/material.dart';
import '../danmaku_plugin_provider.dart';
import '../danmaku_service.dart';
import 'dynamic_danmaku_plugin_coordinator.dart';
import 'hiker_danmaku_plugin_resolver.dart';

/// 动态 `danmaku-provider` 返回载荷标准化器（兼容 XML、JSON 弹幕数组、路径/URL 与候选列表）
class DanmakuPluginPayloadNormalizer {
  DanmakuPluginPayloadNormalizer._();

  static Future<DanmakuMatchResult?> normalizeDanmakuPayload(
    dynamic raw, {
    required String defaultLabel,
    String? matchedTitle,
    required DanmakuPathLoader loadTarget,
  }) async {
    if (raw == null) return null;
    if (raw is DanmakuMatchResult) return raw;
    if (raw is String) {
      final s = raw.trim();
      if (s.isEmpty) return null;
      if (s.contains('<d')) {
        final items = DanmakuItem.parseXmlDanmaku(s)..sort((a, b) => a.time.compareTo(b.time));
        if (items.isNotEmpty) {
          return DanmakuMatchResult(items: items, sourceLabel: defaultLabel, matchedTitle: matchedTitle);
        }
      }
      if (s.startsWith('[')) {
        try {
          return normalizeDanmakuPayload(
            jsonDecode(s),
            defaultLabel: defaultLabel,
            matchedTitle: matchedTitle,
            loadTarget: loadTarget,
          );
        } catch (_) {}
      }
      return loadTarget(s, defaultLabel);
    }
    if (raw is List) {
      final items = _parseDynamicDanmakuList(raw);
      if (items.isNotEmpty) {
        return DanmakuMatchResult(items: items, sourceLabel: defaultLabel, matchedTitle: matchedTitle);
      }
      return null;
    }
    if (raw is Map) {
      final m = Map<String, dynamic>.from(raw);
      final label = '${m['sourceLabel'] ?? ''}'.trim();
      final effectiveLabel = label.isNotEmpty ? label : defaultLabel;
      final title = '${m['matchedTitle'] ?? ''}'.trim();
      final effectiveTitle = title.isNotEmpty ? title : matchedTitle;
      for (final key in const ['items', 'comments', 'danmaku', 'danmuku', 'data', 'list']) {
        if (m[key] is List) {
          final items = _parseDynamicDanmakuList(m[key] as List);
          if (items.isNotEmpty) {
            return DanmakuMatchResult(items: items, sourceLabel: effectiveLabel, matchedTitle: effectiveTitle);
          }
        }
      }
      final xml = m['xml']?.toString().trim() ?? '';
      if (xml.contains('<d')) {
        final items = DanmakuItem.parseXmlDanmaku(xml)..sort((a, b) => a.time.compareTo(b.time));
        if (items.isNotEmpty) {
          return DanmakuMatchResult(items: items, sourceLabel: effectiveLabel, matchedTitle: effectiveTitle);
        }
      }
      for (final key in const ['url', 'path', 'danmakuUrl']) {
        final target = m[key]?.toString().trim() ?? '';
        if (target.isNotEmpty && !target.contains('lazyRule=')) {
          final res = await loadTarget(target, effectiveLabel);
          if (res != null && res.items.isNotEmpty) {
            return DanmakuMatchResult(
              items: res.items,
              sourceLabel: effectiveLabel,
              matchedTitle: effectiveTitle ?? res.matchedTitle,
            );
          }
        }
      }
    }
    return null;
  }

  static List<DanmakuPluginSearchCandidate> normalizeCandidateList(
    dynamic raw, {
    required String defaultProviderId,
    required String defaultLabel,
  }) {
    final list = raw is List
        ? raw
        : (raw is Map ? (raw['candidates'] ?? raw['items'] ?? raw['list']) : null);
    if (list is! List) return const [];
    final out = <DanmakuPluginSearchCandidate>[];
    for (final item in list) {
      if (item is! Map) continue;
      final m = Map<String, dynamic>.from(item);
      final title = '${m['title'] ?? m['animeTitle'] ?? m['name'] ?? ''}'.trim();
      if (title.isEmpty) continue;
      final epTitle = '${m['episodeTitle'] ?? m['epTitle'] ?? ''}'.trim();
      final sourceLabel = '${m['sourceLabel'] ?? defaultLabel}'.trim();
      final actionUrl = '${m['actionUrl'] ?? m['url'] ?? m['path'] ?? ''}'.trim();
      final expandable = m['expandable'] == true || m['hasEpisodes'] == true;
      out.add(DanmakuPluginSearchCandidate(
        providerId: '${m['providerId'] ?? defaultProviderId}',
        sourceLabel: sourceLabel.isNotEmpty ? sourceLabel : defaultLabel,
        title: title,
        episodeTitle: epTitle,
        subtitle: '${m['subtitle'] ?? m['desc'] ?? ''}'.trim(),
        channel: '${m['channel'] ?? ''}'.trim(),
        actionUrl: actionUrl,
        expandable: expandable,
        rawPayload: m,
      ));
    }
    return out;
  }

  static List<DanmakuItem> _parseDynamicDanmakuList(List<dynamic> rawList) {
    final items = <DanmakuItem>[];
    for (final el in rawList) {
      if (el is DanmakuItem) {
        items.add(el);
      } else if (el is List) {
        items.add(DanmakuItem.fromDdpList(el));
      } else if (el is Map) {
        final text = '${el['text'] ?? el['content'] ?? el['v'] ?? ''}'.trim();
        if (text.isEmpty) continue;
        final time = (el['time'] is num)
            ? (el['time'] as num).toDouble()
            : (double.tryParse('${el['time'] ?? el['t'] ?? 0}') ?? 0.0);
        final mode = (el['mode'] is num)
            ? (el['mode'] as num).toInt()
            : (int.tryParse('${el['mode'] ?? el['m'] ?? 1}') ?? 1);
        final color = _parseColor(el['color'] ?? el['c']);
        items.add(DanmakuItem(time: time, mode: mode, color: color, text: text));
      }
    }
    items.sort((a, b) => a.time.compareTo(b.time));
    return items;
  }

  static Color _parseColor(dynamic raw) {
    if (raw is int) return Color(0xFF000000 | raw);
    final s = '${raw ?? ''}'.trim();
    if (s.startsWith('#')) {
      final val = int.tryParse(s.substring(1), radix: 16);
      if (val != null) return Color(0xFF000000 | val);
    }
    final parsed = int.tryParse(s);
    return Color(0xFF000000 | (parsed ?? 0xFFFFFF));
  }
}
