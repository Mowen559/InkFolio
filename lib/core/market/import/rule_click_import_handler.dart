import 'package:flutter/material.dart';
import '../../../presentation/pages/rules/rule_import_dialog.dart';
import '../rule_import_service.dart';
import 'rule_command_classifier.dart';
import 'rule_text_resolver.dart';

/// 规则页与网页内「导入到海阔」点击导入统一协调器
class RuleClickImportHandler {
  RuleClickImportHandler._();

  static bool _isPrompting = false;

  /// 从 rule:// / hiker://import / 原始口令中提取可导入文本；纯规则标题切页返回 null
  static String? extractImportPayload(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) return null;

    if (trimmed.toLowerCase().startsWith('hiker://import')) {
      return _extractHikerImportUri(trimmed);
    }

    if (trimmed.toLowerCase().startsWith('rule://')) {
      return _extractRuleSchemePayload(trimmed.substring(7));
    }

    if (trimmed.startsWith('海阔视界') || RuleCommandClassifier.isRuleCommand(trimmed)) {
      return trimmed;
    }

    return null;
  }

  /// 判断一个 URL 或动作文本是否属于点击导入指令
  static bool isImportUrl(String rawInput) => extractImportPayload(rawInput) != null;

  static String? _extractHikerImportUri(String raw) {
    final suffix = raw.substring('hiker://import'.length);
    if (suffix.startsWith('?')) {
      final uri = Uri.tryParse('http://dummy$suffix');
      final candidate = uri?.queryParameters['url'] ??
          uri?.queryParameters['rule'] ??
          uri?.queryParameters['data'] ??
          uri?.queryParameters['text'] ??
          '';
      if (candidate.trim().isNotEmpty) {
        return extractImportPayload(candidate) ?? candidate.trim();
      }
    }
    final stripped = suffix.replaceFirst(RegExp(r'^[@/:]+'), '').trim();
    if (stripped.isEmpty) return null;
    try {
      return Uri.decodeComponent(stripped);
    } catch (_) {
      return stripped;
    }
  }

  static String? _extractRuleSchemePayload(String body) {
    var decoded = body.trim();
    try {
      decoded = Uri.decodeComponent(decoded).trim();
    } catch (_) {}
    if (decoded.isEmpty) return null;

    // 1. 若解码后本身已是 JSON / 规则口令 / HTTP 规则链接，直接返回
    if (_looksLikeImportableText(decoded)) {
      return decoded;
    }

    // 2. 兼容海阔原生 DetailUIHelper：rule://<Base64>
    final compact = body.replaceAll(RegExp(r'\s+'), '');
    if (compact.length >= 8 && RegExp(r'^[A-Za-z0-9+/=_-]+$').hasMatch(compact)) {
      final b64Text = RuleTextResolver.safeDecodeBase64(compact)?.trim();
      if (b64Text != null &&
          b64Text.isNotEmpty &&
          !b64Text.contains('\uFFFD') &&
          (_looksLikeImportableText(b64Text) || b64Text.length > 40)) {
        return b64Text;
      }
    }

    return null;
  }

  static bool _looksLikeImportableText(String text) {
    if (text.startsWith('{') && text.endsWith('}')) return true;
    if (text.startsWith('[') && text.endsWith(']')) return true;
    if (text.startsWith('海阔视界') ||
        text.startsWith('http://') ||
        text.startsWith('https://')) {
      return true;
    }
    return RuleCommandClassifier.isRuleCommand(text);
  }

  /// 弹出导入确认并执行规则导入与刷新通知
  static Future<void> promptAndImport(
    BuildContext context, {
    required String rawCommand,
    VoidCallback? onImported,
  }) async {
    if (_isPrompting || !context.mounted) return;
    final payload = extractImportPayload(rawCommand) ?? rawCommand.trim();
    if (payload.isEmpty) return;

    final previewTitle = RuleCommandClassifier.extractRuleTitlePreview(payload);
    final badge = RuleCommandClassifier.getRuleKindBadge(payload);

    _isPrompting = true;
    bool? confirmed;
    try {
      confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Row(
            children: [
              Icon(Icons.download_for_offline_outlined, color: Colors.blueAccent),
              SizedBox(width: 10),
              Text('导入小程序规则', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.blue.withAlpha(24),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(badge, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.blueAccent)),
              ),
              const SizedBox(height: 10),
              Text('检测到规则「$previewTitle」，是否立即解析并导入到本地？', style: const TextStyle(fontSize: 14)),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('确认导入')),
          ],
        ),
      );
    } finally {
      _isPrompting = false;
    }

    if (confirmed != true || !context.mounted) return;
    await RuleImportDialog.importRuleFromText(
      context: context,
      rawText: payload,
      useAutoGroupRecommendation: true,
      onReloadRules: () async {
        RuleImportService.changeNotifier.notifyRuleChanged();
        onImported?.call();
      },
    );
  }
}
