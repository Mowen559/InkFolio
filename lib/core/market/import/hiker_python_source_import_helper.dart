import 'package:path/path.dart' as p;
import '../../toolkits/local_resource_import_service.dart';
import '../rule_import_service.dart';
import 'hiker_archive_models.dart';

/// 独立 `.py` 脚本与含 `.py` 扩展资源的通用导入辅助（入库至影客数据源，不写入小程序列表）
class HikerPythonSourceImportHelper {
  HikerPythonSourceImportHelper._();

  static String? _resolvePySandboxDir(String? sandboxRootOverride) {
    final trimmed = sandboxRootOverride?.trim() ?? '';
    return trimmed.isEmpty ? null : p.join(trimmed, 'rules', 'PyHub', 'py');
  }

  static Future<HikerArchiveImportResult> importStandalonePyFile(
    String filePath, {
    String? sandboxRootOverride,
  }) async {
    final summary = await LocalResourceImportService.importPaths(
      [filePath],
      sandboxPyDirOverride: _resolvePySandboxDir(sandboxRootOverride),
    );
    if (summary.importedResources <= 0) {
      return HikerArchiveImportResult(
        success: false,
        kind: HikerArchiveKind.pythonSource,
        message: summary.notes.isNotEmpty ? summary.notes.first : '未能识别或导入该 Python 文件',
      );
    }
    Future.microtask(() => RuleImportService.changeNotifier.notifyRuleChanged());
    return HikerArchiveImportResult(
      success: true,
      kind: HikerArchiveKind.pythonSource,
      message: '已识别 Python 扩展源「${p.basenameWithoutExtension(filePath)}」，已自动同步至影客数据源',
      assetFileCount: summary.importedResources,
    );
  }

  static Future<HikerArchiveImportResult?> tryImportLocalZipFallback(
    String zipPath, {
    String? sandboxRootOverride,
  }) async {
    final localRes = await LocalResourceImportService.importZipFile(
      zipPath,
      sandboxPyDirOverride: _resolvePySandboxDir(sandboxRootOverride),
    );
    if (localRes.importedResources <= 0) return null;
    Future.microtask(() => RuleImportService.changeNotifier.notifyRuleChanged());
    return HikerArchiveImportResult(
      success: true,
      kind: HikerArchiveKind.pythonSource,
      message: '已识别并导入 ${localRes.importedResources} 个扩展资源源（含 Python 源），可在影客等应用中直接选用',
      assetFileCount: localRes.importedResources,
      warnings: localRes.notes,
    );
  }
}
