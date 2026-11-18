import 'package:flutter/material.dart';
import '../../presentation/components/hiker_image.dart';
import '../../presentation/components/hiker_select_dialog.dart';
import 'action_models.dart';

/// 动作路由交互式弹窗辅助实现 (输入框、选择底板、确认框)
class ActionDialogHelper {
  /// 提取 input / select / confirm 提示文本
  static String extractInteractionPrompt(
    String baseUrl, {
    required String defaultPrompt,
  }) {
    try {
      final clean = baseUrl.replaceFirst(RegExp(r'^(?:input|select|confirm):\/\/'), '');
      final queryIdx = clean.indexOf('?');
      final promptPart = queryIdx != -1 ? clean.substring(0, queryIdx) : clean;
      String dec = promptPart;
      try {
        dec = Uri.decodeComponent(promptPart);
      } catch (_) {
        dec = promptPart;
      }
      dec = dec.trim();
      return dec.isNotEmpty ? dec : defaultPrompt;
    } catch (_) {
      return defaultPrompt;
    }
  }

  /// 提取 input 默认初始值
  static String extractInteractionDefaultValue(String baseUrl) {
    try {
      final queryIdx = baseUrl.indexOf('?');
      if (queryIdx == -1) return '';
      final valPart = baseUrl.substring(queryIdx + 1);
      String dec = valPart;
      try {
        dec = Uri.decodeComponent(valPart);
      } catch (_) {
        dec = valPart;
      }
      return dec.trim();
    } catch (_) {
      return '';
    }
  }

  /// 提取 select 选项列表
  static List<String> extractSelectOptions(String baseUrl) {
    try {
      final queryIdx = baseUrl.indexOf('?');
      if (queryIdx == -1) return [];
      final optsPart = baseUrl.substring(queryIdx + 1);
      final decodedOpts = Uri.decodeComponent(optsPart);
      return decodedOpts.split(',').where((s) => s.trim().isNotEmpty).toList();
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

  /// 弹出统一底部选项表
  static Future<HikerSelectResult?> showSelectBottomSheet(
    BuildContext context, {
    required String title,
    required List<String> options,
  }) async {
    return HikerSelectDialog.show(
      context,
      title: title,
      options: options,
    );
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
