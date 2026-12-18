import '../database/app_database.dart';
import 'data_bootstrap_models.dart';

typedef BootstrapVarReader = Future<String?> Function(String key);
typedef BootstrapVarWriter = Future<void> Function(String key, String value);

/// 初始化任务断点与安装产物账本持久化仓储（存入 `AppDatabase.hk_storage`）
class BootstrapCheckpointStore {
  static const String storageKey = 'sys_data_bootstrap_state_v1';

  BootstrapCheckpointStore({
    BootstrapVarReader? readVar,
    BootstrapVarWriter? writeVar,
  })  : _readVar = readVar ?? ((k) => AppDatabase.instance.getVar(k)),
        _writeVar = writeVar ?? ((k, v) => AppDatabase.instance.putVar(k, v));

  final BootstrapVarReader _readVar;
  final BootstrapVarWriter _writeVar;

  Future<BootstrapSessionState> load() async {
    try {
      final raw = await _readVar(storageKey);
      if (raw == null || raw.trim().isEmpty) return const BootstrapSessionState();
      return BootstrapSessionState.fromJsonString(raw);
    } catch (_) {
      return const BootstrapSessionState();
    }
  }

  Future<void> save(BootstrapSessionState state) async {
    await _writeVar(storageKey, state.toJsonString());
  }

  Future<void> clear() async {
    await _writeVar(storageKey, '');
  }
}
