import 'dart:io';

import '../../network/hiker_virtual_protocol_resolver.dart';
import '../bridge/filesystem_path_resolver.dart';

/// 统一虚拟文件系统挂载点门面（`HikerVfs`）。
///
/// 收口三大虚拟根语义，禁止业务代码各处重复手拼 `deepcloud_hiker_files`：
/// - `hiker://assets/`：只读内置资产直达；
/// - `hiker://files/`：唯一规范持久化根目录（读取兼容双根回读）；
/// - `hiker://cache/`：可安全清理的临时媒体缓存根。
class HikerVfs {
  HikerVfs._();

  static const String assetsScheme = 'hiker://assets/';
  static const String filesScheme = 'hiker://files/';
  static const String cacheScheme = 'hiker://cache/';

  static bool isAssetUri(String? uri) =>
      (uri ?? '').trim().startsWith(assetsScheme);

  static bool isFilesUri(String? uri) =>
      (uri ?? '').trim().startsWith(filesScheme);

  static bool isCacheUri(String? uri) =>
      (uri ?? '').trim().startsWith(cacheScheme);

  /// 同步解析 `hiker://assets/<name>`（自动剥离 query/hash），非资产 URI 返回 null。
  static String? resolveAssetSync(String rawUri) {
    final trimmed = rawUri.trim();
    if (!trimmed.startsWith(assetsScheme)) return null;
    final assetName =
        trimmed.substring(assetsScheme.length).split('?').first.split('#').first;
    if (assetName.isEmpty) return null;
    final code = HikerVirtualProtocolResolver.resolveBuiltinAssetSync(assetName);
    return (code != null && code.isNotEmpty) ? code : '';
  }

  /// 规范化 `hiker://files/` 持久化根目录（直接使用 `persistentRootDirectory`，杜绝双拼）。
  static Directory? filesRoot() {
    final root = FilesystemPathResolver.persistentRootDirectory;
    if (root == null || root.isEmpty) return null;
    return Directory(root);
  }

  /// 临时缓存扫描根目录（与 [filesRoot] 一致，供缓存清理服务按媒体扩展名安全过滤）。
  static Directory? cacheRoot() => filesRoot();

  /// 解析可读文件（兼容双根与子目录回读）。
  static File? resolveReadableFile(String rawPath, {String? ruleFilesDirectory}) =>
      FilesystemPathResolver.resolveReadableHikerFile(
        rawPath,
        ruleFilesDirectory: ruleFilesDirectory,
      );
}
