import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../../../domain/models/rule.dart';
import '../../engine/hiker_isolate_runner.dart';
import '../../kernel/contribution_models.dart';
import '../../kernel/contribution_registry.dart';
import 'media_transform_plan.dart';

typedef PipelinePlanEvaluator = Future<String> Function({
  required ContributedSlotDescriptor slot,
  required Map<String, dynamic> context,
});

/// 会话级一次编译与熔断缓存器（仅在显式携带 `slotId` 时执行）
class MediaPipelineCompiler {
  MediaPipelineCompiler._();
  static final MediaPipelineCompiler instance = MediaPipelineCompiler._();

  static const int maxCacheEntries = 64;
  static const Duration cacheTtl = Duration(minutes: 10);
  static const Duration compileTimeout = Duration(milliseconds: 2000);
  static const int circuitBreakerThreshold = 3;
  static const Duration circuitCooldown = Duration(seconds: 30);

  final LinkedHashMap<String, ({MediaTransformPlan plan, int expiresAtMs})> _cache = LinkedHashMap();
  final Map<String, ({int failures, int cooldownUntilMs})> _health = {};

  @visibleForTesting
  PipelinePlanEvaluator? evaluatorOverride;

  @visibleForTesting
  ContributedSlotDescriptor? Function(String slotId)? slotLookupOverride;

  void clearCache() {
    _cache.clear();
    _health.clear();
  }

  bool isCoolingDown(String slotId, {int? nowMs}) {
    final h = _health[slotId];
    if (h == null) return false;
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    return h.cooldownUntilMs > now;
  }

  /// 按 `slotId` 编译或命中缓存返回 [MediaTransformPlan]；任何缺失/超时/异常静默返回 null
  Future<MediaTransformPlan?> resolvePlan({
    required String? slotId,
    required String targetUrl,
    String? contentType,
    Map<String, String> headers = const {},
    String? ruleTitle,
  }) async {
    final cleanId = (slotId ?? '').trim();
    if (cleanId.isEmpty) return null;

    final now = DateTime.now().millisecondsSinceEpoch;
    if (isCoolingDown(cleanId, nowMs: now)) return null;

    final scopeKey = _buildScopeKey(targetUrl);
    final cacheKey = '$cleanId|$scopeKey';
    final cached = _cache.remove(cacheKey);
    if (cached != null && cached.expiresAtMs > now) {
      _cache[cacheKey] = cached;
      return cached.plan;
    }

    final slot = slotLookupOverride != null
        ? slotLookupOverride!(cleanId)
        : _findRegisteredSlot(cleanId);
    if (slot == null) {
      debugPrint('[MediaPipeline] 静默跳过未安装插槽: $cleanId');
      return null;
    }

    try {
      final plan = await _compileOnce(
        slot: slot,
        slotId: cleanId,
        targetUrl: targetUrl,
        contentType: contentType,
        headers: headers,
        ruleTitle: ruleTitle,
      ).timeout(compileTimeout);
      if (plan == null) {
        _recordFailure(cleanId, now);
        return null;
      }
      _health.remove(cleanId);
      while (_cache.length >= maxCacheEntries) {
        _cache.remove(_cache.keys.first);
      }
      _cache[cacheKey] = (plan: plan, expiresAtMs: now + cacheTtl.inMilliseconds);
      return plan;
    } catch (e) {
      debugPrint('[MediaPipeline] 插槽编译失败/超时，静默回退 ($cleanId): $e');
      _recordFailure(cleanId, now);
      return null;
    }
  }

  Future<MediaTransformPlan?> _compileOnce({
    required ContributedSlotDescriptor slot,
    required String slotId,
    required String targetUrl,
    String? contentType,
    required Map<String, String> headers,
    String? ruleTitle,
  }) async {
    final target = slot.target;
    // 1. 纯声明式 JSON（零 JS 沙箱开销）
    final directPlan = target['plan'];
    if (directPlan is Map) {
      return MediaTransformPlan.tryParseJson(
        slotId,
        Map<String, dynamic>.from(directPlan),
        backend: TransformBackend.native,
      );
    }

    // 2. 控制面 JS 仅执行 1 次算钥匙/生成声明式 Plan
    final entryJs = target['entry']?.toString().trim() ?? '';
    if (entryJs.isEmpty) return null;
    final ctx = <String, dynamic>{
      'url': targetUrl,
      'contentType': contentType ?? '',
      'headers': headers,
      'ruleTitle': ruleTitle ?? '',
    };
    final evaluator = evaluatorOverride ?? _defaultEvalJs;
    final raw = await evaluator(slot: slot, context: ctx);
    final trimmed = raw.trim();
    if (!trimmed.startsWith('{') || !trimmed.endsWith('}')) return null;
    final decoded = jsonDecode(trimmed);
    if (decoded is! Map<String, dynamic> || decoded['handled'] == false) return null;
    return MediaTransformPlan.tryParseJson(
      slotId,
      decoded,
      backend: TransformBackend.js,
    );
  }

  static Future<String> _defaultEvalJs({
    required ContributedSlotDescriptor slot,
    required Map<String, dynamic> context,
  }) async {
    final entryJs = (slot.target['entry']?.toString() ?? '')
        .replaceFirst(RegExp(r'^\s*\.?js:\s*', caseSensitive: false), '');
    final wrapped = '''js:
var MY_PIPELINE_CTX = ${jsonEncode(context)};
var __res = (function() { $entryJs })();
var __out = (__res != null && typeof __res === 'object') ? JSON.stringify(__res) : String(__res == null ? '' : __res);
setResult([{ title: '__dc_pipe__', desc: '', url: 'hiker://empty', extra: { raw: __out } }]);
''';
    final rule = HikerRule(
      id: 'pipeline_${slot.id}',
      title: slot.label.isNotEmpty ? slot.label : slot.id,
      url: 'hiker://empty',
      type: 'home',
    );
    final items = await HikerIsolateRunner.execute(
      rule: rule,
      currentUrl: context['url']?.toString() ?? 'hiker://empty',
      codeToExecute: wrapped,
      myType: 'home',
      timeout: compileTimeout,
    );
    if (items.isEmpty) return '';
    return items.first.extra['raw']?.toString() ?? '';
  }

  void _recordFailure(String slotId, int nowMs) {
    final prev = _health[slotId];
    final count = (prev?.failures ?? 0) + 1;
    final cooldown = count >= circuitBreakerThreshold
        ? nowMs + circuitCooldown.inMilliseconds
        : 0;
    _health[slotId] = (
      failures: cooldown > 0 ? 0 : count,
      cooldownUntilMs: cooldown,
    );
  }

  static ContributedSlotDescriptor? _findRegisteredSlot(String slotId) {
    final all = ContributionRegistry.instance.extensions.allRegisteredSlots;
    for (final s in all) {
      if (!s.slot.startsWith('media.pipeline.')) continue;
      if (s.id == slotId || s.uniqueKey == slotId) return s;
    }
    return null;
  }

  static String _buildScopeKey(String rawUrl) {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null || uri.host.isEmpty) return rawUrl;
    final segs = uri.pathSegments;
    final prefix = segs.length > 1 ? '/${segs.take(segs.length - 1).join('/')}' : '/';
    return '${uri.scheme}://${uri.host}$prefix';
  }
}
