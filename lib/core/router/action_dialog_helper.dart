import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../../presentation/components/hiker_image.dart';
import '../../presentation/components/hiker_select_dialog.dart';
import 'action/action_params_and_prompt.dart';
import 'action_models.dart';

/// 动作路由交互式弹窗辅助实现 (输入框、选择底板、确认框)
class ActionDialogHelper {
  /// 安全解码 percent 编码文本（透传至统一解码实现）
  static String safeDecodeUriComponent(String raw) =>
      ActionParamsAndPrompt.safeDecodeUriComponent(raw);

  /// 提取 input / select / confirm 提示文本
  static String extractInteractionPrompt(
    String baseUrl, {
    required String defaultPrompt,
  }) =>
      ActionParamsAndPrompt.extractInteractionPrompt(
        baseUrl,
        defaultPrompt: defaultPrompt,
      );

  /// 提取 input 默认初始值
  static String extractInteractionDefaultValue(String baseUrl) =>
      ActionParamsAndPrompt.extractInteractionDefaultValue(baseUrl);

  /// 提取 select 选项列表 (支持带问号参数 select://title?opts 与直连 select://opts，兼容 , 与 && 分隔)
  static List<String> extractSelectOptions(String baseUrl) {
    try {
      var optsPart = ActionParamsAndPrompt.splitSelectPromptAndOptions(
        baseUrl,
        defaultPrompt: '请选择',
      ).optionsPart;
      if (optsPart.isEmpty) return [];
      optsPart = optsPart.replaceFirst(RegExp(r'(?:&(?:col|def)=-?\d+)+$'), '');
      if (optsPart.contains('&&') || optsPart.contains(',')) {
        final separator = optsPart.contains('&&') ? '&&' : ',';
        return optsPart
            .split(separator)
            .map((s) => ActionParamsAndPrompt.safeDecodeUriComponent(s).trim())
            .where((s) => s.isNotEmpty)
            .toList();
      }
      final decodedOpts = ActionParamsAndPrompt.safeDecodeUriComponent(optsPart);
      final separator = decodedOpts.contains('&&') ? '&&' : ',';
      return decodedOpts
          .split(separator)
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// 弹出统一输入弹窗 (支持图文验证码/表单输入)
  static Future<String?> showInputDialog(
    BuildContext context, {
    required String title,
    String initialValue = '',
    String? imageUrl,
  }) async {
    final textController = TextEditingController(text: initialValue);
    return await showDialog<String>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: Text(
            title,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (imageUrl != null && imageUrl.trim().isNotEmpty) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      color: Colors.black12,
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      alignment: Alignment.center,
                      child: HikerImage(
                        imageUrl: imageUrl.trim(),
                        height: 54,
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                TextField(
                  controller: textController,
                  autofocus: true,
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                    hintText: '请输入...',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(null),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(textController.text.trim()),
              child: const Text('确定'),
            ),
          ],
        );
      },
    );
  }

  /// 弹出扫码二维码弹窗（对齐海阔 createQRCode）
  static Future<void> showQrCodeDialog(
    BuildContext context, {
    required String text,
    VoidCallback? onClosed,
  }) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => AlertDialog(
        title: const Text('扫码登录'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
              ),
              child: QrImageView(
                data: text,
                version: QrVersions.auto,
                size: 210,
                backgroundColor: Colors.white,
              ),
            ),
            const SizedBox(height: 12),
            const Text('请使用对应 App 扫描二维码确认', style: TextStyle(fontSize: 12.5)),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
    onClosed?.call();
  }

  /// 弹出统一底部选项表
  static Future<HikerSelectResult?> showSelectBottomSheet(
    BuildContext context, {
    required String title,
    required List<String> options,
    int? initialSelectedIndex,
    String? extraButtonTitle,
  }) async {
    return HikerSelectDialog.show(
      context,
      title: title,
      options: options,
      initialSelectedIndex: initialSelectedIndex,
      extraButtonTitle: extraButtonTitle,
    );
  }

  /// 从 showSelectOptions 的载荷提取显示标题列表
  static List<String> extractOptionLabels(dynamic rawOptions) {
    final List<String> labels = [];
    if (rawOptions is List) {
      for (final opt in rawOptions) {
        if (opt is Map) {
          labels.add(opt['title']?.toString() ?? opt['name']?.toString() ?? opt.toString());
        } else {
          labels.add(opt?.toString() ?? '');
        }
      }
    }
    return labels;
  }

  static String _encodeJsLiteral(String raw) => jsonEncode(raw)
      .replaceAll('\u2028', r'\u2028')
      .replaceAll('\u2029', r'\u2029');

  /// 构造 showSelectOptions 选中后的 JS 回调执行脚本文本
  static String buildSelectCallbackScript(
    String callbackJs,
    HikerSelectResult selected,
  ) {
    final encodedVal = _encodeJsLiteral(selected.value);
    final encodedCallback = _encodeJsLiteral(callbackJs);
    return '''(() => {
      var input = $encodedVal;
      var MY_INDEX = ${selected.index};
      var __cbSrc = $encodedCallback;
      var __cbFn;
      try {
        __cbFn = new Function('input', 'MY_INDEX', 'return (' + __cbSrc + ');');
      } catch (_) {
        __cbFn = new Function('input', 'MY_INDEX', __cbSrc);
      }
      var __cbRes = __cbFn(input, MY_INDEX);
      if (typeof __cbRes === 'function') {
        __cbRes = __cbRes(input, MY_INDEX);
      }
      return __cbRes;
    })()''';
  }

  /// 弹出统一确认提示框
  static Future<bool?> showConfirmDialog(
    BuildContext context, {
    required String message,
  }) async {
    return await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: const Text('提示', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('确定'),
            ),
          ],
        );
      },
    );
  }
}
