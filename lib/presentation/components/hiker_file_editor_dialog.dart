import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import '../../core/database/app_database.dart';
import '../../core/engine/hiker_debug_console.dart';
import '../../core/engine/js_engine.dart';

/// 海阔视界沙箱文件在线编辑器与查看器 (服务于 editFile://、openFile:// 与规则调试)
class HikerFileEditorDialog {
  static File _resolveSandboxFile(String rawPath) {
    var rel = rawPath.trim();
    if (rel.startsWith('hiker://files/')) {
      rel = rel.substring('hiker://files/'.length);
    } else if (rel.startsWith('file://')) {
      rel = rel.replaceFirst(RegExp(r'^file://+'), '');
    }
    rel = rel.replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');
    final segments = rel
        .split('/')
        .where((s) => s.isNotEmpty && s != '.' && s != '..')
        .toList();
    final rootDir = Directory(
      p.join(Directory.systemTemp.path, 'deepcloud_hiker_files'),
    );
    final safePath = segments.isEmpty ? 'untitled.txt' : p.joinAll(segments);
    return File(p.join(rootDir.path, safePath));
  }

  /// 读取海阔文件（优先规则命名空间变量 -> 全局变量 -> 本地沙箱磁盘）
  static Future<String> readHikerFile(String filePath, {String? ruleTitle}) async {
    if (ruleTitle != null && ruleTitle.isNotEmpty) {
      final scoped = await AppDatabase.instance.getVar('$ruleTitle@$filePath');
      if (scoped != null) return scoped;
    }
    final globalVal = await AppDatabase.instance.getVar(filePath);
    if (globalVal != null) return globalVal;
    final file = _resolveSandboxFile(filePath);
    if (await file.exists()) {
      return await file.readAsString();
    }
    return '';
  }

  /// 持久化写入海阔文件（同步写入 SQLite 变量、内存缓存与本地沙箱磁盘）
  static Future<void> writeHikerFile(
    String filePath,
    String content, {
    String? ruleTitle,
  }) async {
    if (ruleTitle != null && ruleTitle.isNotEmpty) {
      final scopedKey = '$ruleTitle@$filePath';
      await AppDatabase.instance.putVar(scopedKey, content);
      HikerJsEngine.updateVarMemoryCache(scopedKey, content);
    }
    await AppDatabase.instance.putVar(filePath, content);
    HikerJsEngine.updateVarMemoryCache(filePath, content);
    try {
      final file = _resolveSandboxFile(filePath);
      await file.parent.create(recursive: true);
      await file.writeAsString(content);
    } catch (_) {}
  }

  /// 打开文件编辑/查看弹窗，返回 true 表示已保存修改
  static Future<bool> show(
    BuildContext context, {
    required String filePath,
    String? ruleTitle,
    bool readOnly = false,
  }) async {
    final initial = await readHikerFile(filePath, ruleTitle: ruleTitle);
    if (!context.mounted) return false;
    final controller = TextEditingController(text: initial);

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Icon(readOnly ? Icons.description_outlined : Icons.edit_note_rounded, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                filePath,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 520,
          height: 360,
          child: TextField(
            controller: controller,
            readOnly: readOnly,
            maxLines: null,
            expands: true,
            textAlignVertical: TextAlignVertical.top,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5, height: 1.45),
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              hintText: '文件内容为空...',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: controller.text));
              ScaffoldMessenger.of(ctx).showSnackBar(
                const SnackBar(content: Text('已复制全部内容'), duration: Duration(seconds: 1)),
              );
            },
            child: const Text('复制'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(readOnly ? '关闭' : '取消'),
          ),
          if (!readOnly)
            FilledButton(
              onPressed: () async {
                await writeHikerFile(filePath, controller.text, ruleTitle: ruleTitle);
                if (ctx.mounted) Navigator.pop(ctx, true);
              },
              child: const Text('保存'),
            ),
        ],
      ),
    );
    controller.dispose();
    return saved == true;
  }

  /// 打开规则运行实时调试日志弹窗
  static Future<void> showDebugLogs(BuildContext context, {String? ruleTitle}) async {
    final text = HikerDebugConsole.instance.exportText(ruleTitle: ruleTitle);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ruleTitle == null ? '规则运行调试日志' : '调试日志 · $ruleTitle'),
        content: SizedBox(
          width: 560,
          height: 380,
          child: SingleChildScrollView(
            child: SelectableText(
              text.isEmpty ? '暂无运行日志' : text,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12, height: 1.4),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              HikerDebugConsole.instance.clear();
              Navigator.pop(ctx);
            },
            child: const Text('清空'),
          ),
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: text));
              ScaffoldMessenger.of(ctx).showSnackBar(
                const SnackBar(content: Text('已复制调试日志'), duration: Duration(seconds: 1)),
              );
            },
            child: const Text('复制'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }
}
