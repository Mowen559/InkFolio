import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../config/app_settings.dart';
import 'rule_import_service.dart';

/// 剪贴板规则口令嗅探结果
class ClipboardRuleDetection {
  final String rawText;
  final String title;
  final String kindBadge;

  const ClipboardRuleDetection({
    required this.rawText,
    required this.title,
    required this.kindBadge,
  });
}

/// 全局海阔规则云剪切板检测器 (RuleClipboardDetector)
/// 100% 对齐原版海阔视界与 PC 统一导入模态：
/// 1. 支持 PasteMe (云6oooole)、cmd.im (云5oooole)、NetCut (云2oooole)、￥home_rule_v2￥、Base64 与 JSON 直链
/// 2. 具备导出防自激守卫与历史已读去重，杜绝重复弹窗骚扰
/// 3. 可在 AppSettings 随时开启/关闭剪切板检测
class RuleClipboardDetector {
  static final RuleClipboardDetector instance = RuleClipboardDetector._internal();
  factory RuleClipboardDetector() => instance;
  RuleClipboardDetector._internal();

  String? _lastHandledText;
  String? _lastExportedText;
  bool _isDialogShowing = false;
  int _suppressDepth = 0;

  /// 在文件选择器等系统弹窗期间抑制自动剪贴板弹窗抢占路由栈
  void beginSuppress() => _suppressDepth++;
  void endSuppress() {
    if (_suppressDepth > 0) _suppressDepth--;
  }

  /// 标记刚导出的口令，避免自复制时误报
  void markAsExported(String text) {
    _lastExportedText = text.trim();
    _lastHandledText = text.trim();
  }

  /// 重置检测记忆（供手动点击“检测剪贴板”或单测时强制重置）
  void resetHistory() {
    _lastHandledText = null;
    _lastExportedText = null;
  }

  /// 检查当前系统剪贴板
  Future<ClipboardRuleDetection?> detect() async {
    if (!AppSettings.instance.autoDetectClipboard) return null;

    try {
      final clip = await Clipboard.getData(Clipboard.kTextPlain);
      final text = clip?.text?.trim() ?? '';
      if (text.isEmpty || text.length < 5) return null;

      // 1. 去重守卫：与上一次处理或导出的口令相同则忽略
      if (text == _lastHandledText || text == _lastExportedText) {
        return null;
      }

      // 2. 特征校验：是否符合海阔小程序规则特征
      final importService = RuleImportService.instance;
      if (!importService.isRuleCommand(text)) {
        return null;
      }

      final title = importService.extractRuleTitlePreview(text);
      final badge = importService.getRuleKindBadge(text);

      return ClipboardRuleDetection(
        rawText: text,
        title: title,
        kindBadge: badge,
      );
    } catch (e) {
      debugPrint('[RuleClipboardDetector] 剪贴板读取异常: $e');
      return null;
    }
  }

  /// 触发剪贴板扫描并弹出确认导入对话框
  Future<void> checkAndPrompt(BuildContext context) async {
    if (_suppressDepth > 0 || _isDialogShowing || !context.mounted) return;

    final detection = await detect();
    if (detection == null || !context.mounted) return;

    // 记录已检测文本，避免反复弹出
    _lastHandledText = detection.rawText;
    _isDialogShowing = true;

    try {
      await showDialog<bool>(
        context: context,
        barrierDismissible: true,
        builder: (ctx) => _ClipboardImportDialog(detection: detection),
      );
    } finally {
      _isDialogShowing = false;
    }
  }
}

class _ClipboardImportDialog extends StatefulWidget {
  final ClipboardRuleDetection detection;
  const _ClipboardImportDialog({required this.detection});

  @override
  State<_ClipboardImportDialog> createState() => _ClipboardImportDialogState();
}

class _ClipboardImportDialogState extends State<_ClipboardImportDialog> {
  bool _isImporting = false;
  String? _errorMsg;

  Future<void> _doImport() async {
    setState(() {
      _isImporting = true;
      _errorMsg = null;
    });

    try {
      final res = await RuleImportService.instance.parseAndImport(widget.detection.rawText);
      if (!mounted) return;

      if (res.success) {
        Navigator.of(context).pop(true);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('🎉 ${res.message}'),
            backgroundColor: Colors.teal.shade700,
            behavior: SnackBarBehavior.floating,
          ),
        );
      } else {
        setState(() {
          _isImporting = false;
          _errorMsg = res.message;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isImporting = false;
        _errorMsg = '解析导入异常: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      actionsPadding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.teal.withOpacity(0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.cloud_download_rounded, color: Colors.teal, size: 22),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Text(
              '检测到规则口令',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: Colors.teal.withOpacity(0.1),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: Colors.teal.withOpacity(0.3), width: 0.8),
            ),
            child: Text(
              widget.detection.kindBadge,
              style: const TextStyle(fontSize: 11, color: Colors.teal, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 6),
            Text(
              '是否立即解析并导入此海阔规则？',
              style: TextStyle(fontSize: 13, color: theme.hintColor),
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: isDark ? Colors.white.withOpacity(0.04) : Colors.black.withOpacity(0.03),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: theme.dividerColor.withOpacity(0.1)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.apps_rounded, size: 16, color: Colors.teal),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          widget.detection.title,
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    widget.detection.rawText,
                    style: TextStyle(fontSize: 11, color: theme.hintColor, height: 1.3),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            if (_errorMsg != null) ...[
              const SizedBox(height: 10),
              Text(
                '⚠️ $_errorMsg',
                style: const TextStyle(fontSize: 12, color: Colors.redAccent),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isImporting ? null : () => Navigator.of(context).pop(false),
          child: Text('忽略', style: TextStyle(color: theme.hintColor)),
        ),
        FilledButton.icon(
          onPressed: _isImporting ? null : _doImport,
          icon: _isImporting
              ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Icon(Icons.download_rounded, size: 16),
          label: Text(_isImporting ? '正在解析...' : '立即导入'),
          style: FilledButton.styleFrom(
            backgroundColor: Colors.teal,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          ),
        ),
      ],
    );
  }
}
