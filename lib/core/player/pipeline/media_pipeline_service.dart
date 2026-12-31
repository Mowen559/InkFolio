import 'dart:io';
import 'dart:typed_data';
import 'media_pipeline_compiler.dart';
import 'media_stream_transformers.dart';
import 'media_transform_plan.dart';

/// 显式绑定媒体变换管线统一对外门面（同时服务在线音视频代理、离线下载与加密图片）
class MediaPipelineService {
  MediaPipelineService._();

  static WasmTransformRuntime? wasmRuntime;

  /// 从显式 `pipe` 查询参数、`#pipe=<id>` 片段或规则静态绑定提取 `slotId`；无绑定立即返回 null
  static String? extractExplicitSlotId({
    String? explicitParam,
    String? targetUrl,
    String? ruleTitle,
  }) {
    final direct = (explicitParam ?? '').trim();
    if (direct.isNotEmpty) return direct;
    if (targetUrl != null && targetUrl.contains('pipe=')) {
      final fragMatch = RegExp(r'#pipe=([^&#]+)').firstMatch(targetUrl);
      if (fragMatch != null) return Uri.decodeComponent(fragMatch.group(1)!).trim();
    }
    return MediaPipelineBindingStore.instance.lookupForRule(ruleTitle);
  }

  /// 解析会话级 [MediaTransformPlan]（无显式绑定时 O(1) 返回 null，零开销）
  static Future<MediaTransformPlan?> resolvePlan({
    String? explicitParam,
    required String targetUrl,
    String? contentType,
    Map<String, String> headers = const {},
    String? ruleTitle,
  }) async {
    final slotId = extractExplicitSlotId(
      explicitParam: explicitParam,
      targetUrl: targetUrl,
      ruleTitle: ruleTitle,
    );
    if (slotId == null || slotId.isEmpty) return null;
    final plan = await MediaPipelineCompiler.instance.resolvePlan(
      slotId: slotId,
      targetUrl: targetUrl,
      contentType: contentType,
      headers: headers,
      ruleTitle: ruleTitle,
    );
    if (plan != null && wasmRuntime == null && plan.ops.any((op) => op is WasmOp)) {
      stderr.writeln('[MediaPipelineService] 变换计划含 WasmOp 但 wasmRuntime 未注册，已安全降级跳过管线: slot=$slotId');
      return null;
    }
    return plan;
  }

  /// 依据算子是否支持随机访问，计算发往上游的 `Range` 头：
  /// - 非随机访问（`AesCbc` / `SyncAlign`）强制剥离上游 `Range` 拉完整流从第 0 字节解密；
  /// - 随机访问（`SkipPrefix` / `AesCtr` / `Xor`）保留或平移 `Range`。
  static String? computeUpstreamRange(MediaTransformPlan plan, String? clientRange) {
    if (!plan.supportsRandomAccess) return null;
    return MediaStreamTransformers.rewriteRangeForSkip(clientRange, plan.leadingSkipBytes);
  }

  /// 从客户端 `Range` 头解析起始字节偏移（供 `AesCtr` / `Xor` 计算初始 Counter/掩码相位）
  static int parseRangeStartOffset(String? clientRange) {
    if (clientRange == null || clientRange.trim().isEmpty) return 0;
    final m = RegExp(r'^bytes=(\d+)-').firstMatch(clientRange.trim());
    return m != null ? (int.tryParse(m.group(1)!) ?? 0) : 0;
  }

  /// 将上游 HTTP 响应流经 [plan] 纯流式变换后写入客户端 [HttpResponse]（恒定内存，无整片缓冲）
  static Future<void> pipeHttpResponse({
    required HttpClientResponse upstream,
    required HttpRequest clientReq,
    required MediaTransformPlan plan,
    String? clientRange,
  }) async {
    final res = clientReq.response;
    final startOffset = plan.supportsRandomAccess ? parseRangeStartOffset(clientRange) : 0;
    res.headers.set('Access-Control-Allow-Origin', '*');
    res.headers.set('Access-Control-Allow-Headers', '*');

    final outMime = plan.overrideContentType ?? upstream.headers.contentType?.toString();
    if (outMime != null && outMime.isNotEmpty) {
      res.headers.set(HttpHeaders.contentTypeHeader, outMime);
    }

    if (plan.supportsRandomAccess && upstream.statusCode == HttpStatus.partialContent) {
      res.statusCode = HttpStatus.partialContent;
      res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    } else {
      // 非随机访问算子严格返回 200 OK 且不声明 Accept-Ranges，避免播放器发半截 Range
      res.statusCode = HttpStatus.ok;
    }

    final byteStream = upstream.map<Uint8List>(
      (chunk) => chunk is Uint8List ? chunk : Uint8List.fromList(chunk),
    );
    final transformed = byteStream.transform(
      MediaStreamTransformers.buildForPlan(plan, startOffset: startOffset),
    );
    await res.addStream(transformed);
    await res.close();
  }
}
