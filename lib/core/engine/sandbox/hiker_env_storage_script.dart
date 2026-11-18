import 'sandbox_runtime_shims.dart';
import 'sandbox_storage_script.dart';

export 'sandbox_runtime_shims.dart';
export 'sandbox_storage_script.dart';

/// 沙箱持久化存储与运行时模拟垫片门面中立别名
typedef SandboxStorageFacade = HikerEnvStorageScript;

/// 沙箱持久化存储、Java/Android 跨平台垫片与云剪贴板脚本生成器门面
///
/// 核心脚本已拆解至 [SandboxStorageScript] 与 [SandboxRuntimeShims]，
/// 彻底清除违反零内置红线的硬编码第三方业务规则，并保持 100% `build()` 契约兼容。
class HikerEnvStorageScript {
  static String build() {
    return '${SandboxStorageScript.build()}\n${SandboxRuntimeShims.build()}';
  }
}
