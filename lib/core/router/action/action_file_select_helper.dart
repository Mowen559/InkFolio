import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../../engine/bridge/native_directory_picker.dart';
import '../../engine/bridge/storage_permission_helper.dart';

/// 解析后的 `fileSelect://` 选择请求规格
class FileSelectSpec {
  final bool isDirectoryMode;
  final String callbackJs;
  const FileSelectSpec({required this.isDirectoryMode, required this.callbackJs});
}

/// `fileSelect://` 原生文件与目录选择协议解析及执行器
class ActionFileSelectHelper {
  ActionFileSelectHelper._();

  @visibleForTesting
  static Future<String?> Function()? debugDirectoryPickerOverride;

  @visibleForTesting
  static Future<String?> Function()? debugFilePickerOverride;

  static final RegExp _dirModePattern = RegExp(
    r'(?:^|[?&#])(?:type|mode)=(?:dir|directory|folder)(?:[&#@]|$)',
    caseSensitive: false,
  );

  /// 解析 `fileSelect://` URL，区分目录选择与单文件选择并完整保留回调脚本
  static FileSelectSpec parseUrl(String rawUrl) {
    var body = rawUrl.trim();
    if (body.startsWith('fileSelect://')) {
      body = body.substring('fileSelect://'.length).trim();
    }
    String optionsHead = '';
    String callbackJs = body;

    final atJsIdx = body.indexOf('@js=');
    final dotJsIdx = body.indexOf('.js:');
    final jsIdx = body.indexOf('js:');
    int splitIdx = -1;
    int skipLen = 0;
    if (atJsIdx >= 0) {
      splitIdx = atJsIdx;
      skipLen = 4;
    } else if (dotJsIdx >= 0 && (jsIdx < 0 || dotJsIdx < jsIdx)) {
      splitIdx = dotJsIdx;
    } else if (jsIdx >= 0) {
      splitIdx = jsIdx;
    }

    if (splitIdx > 0) {
      optionsHead = body.substring(0, splitIdx).trim();
      callbackJs = body.substring(splitIdx + skipLen).trim();
    } else if (splitIdx == -1 && (body.startsWith('?') || body == 'dir' || body == 'directory')) {
      optionsHead = body;
      callbackJs = '';
    }

    final hashIdx = callbackJs.lastIndexOf('#');
    String trailingHash = '';
    if (hashIdx >= 0) {
      final tail = callbackJs.substring(hashIdx);
      if (_dirModePattern.hasMatch(tail)) {
        trailingHash = tail;
        callbackJs = callbackJs.substring(0, hashIdx).trim();
      }
    }

    final normHead = optionsHead.toLowerCase();
    final isDir = _dirModePattern.hasMatch(normHead) ||
        normHead == 'dir' ||
        normHead == 'directory' ||
        normHead == 'dir@' ||
        normHead == 'directory@' ||
        trailingHash.isNotEmpty;
    return FileSelectSpec(isDirectoryMode: isDir, callbackJs: callbackJs);
  }

  /// 执行文件或原生目录选择并返回规范前斜杠路径（取消返回空字符串）
  static Future<String> pickPath(BuildContext context, FileSelectSpec spec) async {
    await StoragePermissionHelper.ensureExternalStorageAccessIfNeeded(context);
    String? rawPath;
    if (spec.isDirectoryMode) {
      final override = debugDirectoryPickerOverride;
      if (override != null) {
        rawPath = await override();
      } else {
        final handle = await NativeDirectoryPicker.pickDirectory(dialogTitle: '选择文件夹');
        rawPath = handle?.path;
      }
    } else {
      final override = debugFilePickerOverride;
      if (override != null) {
        rawPath = await override();
      } else {
        final picked = await FilePicker.pickFiles();
        rawPath = picked?.files.singleOrNull?.path;
      }
    }
    return (rawPath ?? '').trim().replaceAll(r'\', '/');
  }
}
