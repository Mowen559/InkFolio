import 'package:flutter/foundation.dart';
import '../database/app_database.dart';

/// 工作区交互模式偏好单一事实源（遵守 6.1 系统共用设置规范）
///
/// - `freeAssemblyMode == false`（默认）：标准极简模式，扩展入口呈现「界面与扩展」3 分区画廊，
///   隐藏空预留插槽、`custom.*`、`app:*` 与手动 `entryPage` 挂载等开发者概念。
/// - `freeAssemblyMode == true`：自由拼装 / 开发者模式，解锁完整 6 域 22 槽与底层挂载能力。
/// - 仅允许在「系统设置」内修改此开关，其余业务页只读订阅。
class WorkspaceModePreferences extends ChangeNotifier {
  static final WorkspaceModePreferences instance =
      WorkspaceModePreferences._internal();
  WorkspaceModePreferences._internal();

  static const String storageKey = '__setting_workspace_free_assembly_mode__';

  bool _freeAssemblyMode = false;
  bool _loaded = false;

  @visibleForTesting
  Future<String?> Function(String key)? debugReaderOverride;
  @visibleForTesting
  Future<void> Function(String key, String value)? debugWriterOverride;

  bool get freeAssemblyMode => _freeAssemblyMode;
  bool get developerMode => _freeAssemblyMode;
  bool get isLoaded => _loaded;

  /// 运行态有效开发者模式：本地开关即生效（离线/未登录也可使用，避免登录态变化导致侧栏条目丢失）
  bool effectiveDeveloperModeFor({required bool isLoggedIn}) =>
      _freeAssemblyMode;

  /// 仅由系统设置页调用以更新全局开发者模式
  Future<void> setDeveloperMode(bool enabled) => setFreeAssemblyMode(enabled);

  Future<void> ensureLoaded({bool force = false}) async {
    if (_loaded && !force) return;
    try {
      final raw = debugReaderOverride != null
          ? await debugReaderOverride!(storageKey)
          : await AppDatabase.instance.getVar(storageKey);
      _freeAssemblyMode = raw == '1' || raw == 'true';
    } catch (_) {
      _freeAssemblyMode = false;
    }
    _loaded = true;
    notifyListeners();
  }

  /// 仅由系统设置页调用以更新全局自由拼装模式
  Future<void> setFreeAssemblyMode(bool enabled) async {
    _freeAssemblyMode = enabled;
    _loaded = true;
    notifyListeners();
    try {
      final val = enabled ? '1' : '0';
      if (debugWriterOverride != null) {
        await debugWriterOverride!(storageKey, val);
      } else {
        await AppDatabase.instance.putVar(storageKey, val);
      }
    } catch (_) {}
  }

  @visibleForTesting
  void resetForTest({bool freeAssemblyMode = false}) {
    _freeAssemblyMode = freeAssemblyMode;
    _loaded = true;
    debugReaderOverride = null;
    debugWriterOverride = null;
    notifyListeners();
  }
}
