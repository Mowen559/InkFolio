import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import '../../toolkits/runtime_env_models.dart';
import '../../toolkits/runtime_env_uninstaller.dart';
import '../../workbench/code_environment_config.dart';

typedef AndroidNodeProbeFn = Future<Map<String, dynamic>> Function(String customPath);

/// Android `nodejs-mobile` (`libnode.so`) 原生探测与 `node_start` 宿主桥接。
class CatVodAndroidNodeBridge {
  CatVodAndroidNodeBridge._();

  static const MethodChannel _channel = MethodChannel('deepcloud/node_runtime');

  @visibleForTesting
  static AndroidNodeProbeFn? debugProbeOverride;

  @visibleForTesting
  static Future<Map<String, dynamic>> Function(String? customPath, List<String> args)?
      debugStartHostOverride;

  static Future<Map<String, dynamic>> probeNode({String? customPath}) async {
    final cleanCustom = customPath?.trim() ?? '';
    final override = debugProbeOverride;
    if (override != null) return override(cleanCustom);
    if (!Platform.isAndroid) {
      return {'ok': true, 'available': false, 'loadable': false, 'source': 'none', 'path': cleanCustom};
    }
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('probeNode', {'customPath': cleanCustom});
      return raw ?? const {'ok': false, 'available': false, 'loadable': false, 'error': 'empty probe'};
    } on MissingPluginException {
      return const {'ok': false, 'available': false, 'loadable': false, 'missingPlugin': true};
    } catch (e) {
      return {'ok': false, 'available': false, 'loadable': false, 'error': '$e'};
    }
  }

  static Future<Map<String, dynamic>> startHost({
    String? customPath,
    required List<String> args,
  }) async {
    final cleanCustom = customPath?.trim() ?? '';
    final override = debugStartHostOverride;
    if (override != null) return override(cleanCustom, args);
    if (!Platform.isAndroid) {
      return const {'ok': false, 'started': false, 'error': 'not android'};
    }
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('startHost', {
        'customPath': cleanCustom,
        'args': args,
      });
      return raw ?? const {'ok': false, 'started': false, 'error': 'empty startHost result'};
    } on MissingPluginException {
      return const {'ok': false, 'started': false, 'error': 'Android 原生 deepcloud/node_runtime 通道未注册'};
    } catch (e) {
      return {'ok': false, 'started': false, 'error': '$e'};
    }
  }

  static String formatLoadFailure(Map<String, dynamic> probe) {
    if (probe['isSelinuxWxDenied'] == true) {
      final sdk = probe['sdkInt'] ?? 29;
      return 'Android $sdk W^X 安全策略禁止从应用数据目录 dlopen(${p.basename('${probe['path'] ?? 'libnode.so'}')})，需通过 APK jniLibs 内置或配置远端执行器';
    }
    final err = '${probe['error'] ?? ''}'.trim();
    if (err.contains('undefined symbol')) {
      return 'Android libnode.so 缺少入口符号 ($err)，请使用标准 nodejs-mobile Android libnode.so（导出 node::Start / node_start）';
    }
    if (err.isNotEmpty) return 'Android libnode.so 加载失败: $err';
    return 'Android 端未检测到可用 libnode.so（请导入或安装 nodejs-mobile v18.20.4）';
  }

  static Future<RuntimeEnvItem> buildAndroidProbeItem({
    required CodeEnvironmentConfig config,
    required String platform,
    AndroidNodeProbeFn? androidNodeChecker,
  }) async {
    final customNode = config.nodePath.trim();
    final checker = androidNodeChecker ?? debugProbeOverride;
    if (Platform.isAndroid || checker != null) {
      final probe = checker != null ? await checker(customNode) : await probeNode(customPath: customNode);
      if (probe['missingPlugin'] != true) {
        final loadable = probe['loadable'] == true;
        final path = '${probe['path'] ?? customNode}'.trim();
        final abi = '${probe['primaryAbi'] ?? ''}'.trim();
        final sourceLabel = probe['source'] == 'apk_jniLibs' ? 'APK 原生库' : '沙箱动态库';
        if (loadable && path.isNotEmpty) {
          final sym = '${probe['symbol'] ?? ''}'.trim();
          final isApkBuiltin = probe['source'] == 'apk_jniLibs';
          final sandboxUninstall = !isApkBuiltin && RuntimeEnvUninstaller.hasSandboxArtifact('node', binaryPath: path);
          return RuntimeEnvItem(
            id: 'node',
            name: 'Node.js (CatVod)',
            category: '外部按需依赖',
            available: true,
            platform: platform,
            requiredFor: 'CatVod 猫源与 drpy-node 扩展脚本',
            binaryPath: path,
            version: abi.isNotEmpty ? '$sourceLabel ($abi)' : '沙箱已安装 (${p.basename(path)})',
            installedItems: const ['沙箱 libnode.so / Node 动态库', 'CatVod 猫源 (index.js)', 'drpy-node (DS) 本地扩展'],
            capabilitySummary: 'Android 端：已就绪 ${p.basename(path)}（$sourceLabel${abi.isNotEmpty ? ' · $abi' : ''}），可原生拉起 CatVod Worker。',
            note: sym.isNotEmpty ? 'Android libnode.so ($sym) 原生符号探测通过' : 'Android libnode.so (node::Start) 原生符号探测通过',
            canConfigurePath: true,
            isBuiltin: isApkBuiltin,
            canUninstall: sandboxUninstall,
            canDownloadLocal: !isApkBuiltin,
          );
        }
        if (probe['isSelinuxWxDenied'] == true) {
          final reason = formatLoadFailure(probe);
          return RuntimeEnvItem(
            id: 'node',
            name: 'Node.js (CatVod)',
            category: '外部按需依赖',
            available: false,
            platform: platform,
            requiredFor: 'CatVod 猫源与 drpy-node 扩展脚本',
            binaryPath: path,
            missingItems: const ['APK jniLibs/libnode.so'],
            capabilitySummary: 'Android 端：$reason',
            note: reason,
            canConfigurePath: true,
          );
        }
        if (path.isNotEmpty && '${probe['error'] ?? ''}'.trim().isNotEmpty) {
          final reason = formatLoadFailure(probe);
          return RuntimeEnvItem(
            id: 'node',
            name: 'Node.js (CatVod)',
            category: '外部按需依赖',
            available: false,
            platform: platform,
            requiredFor: 'CatVod 猫源与 drpy-node 扩展脚本',
            binaryPath: path,
            missingItems: const ['匹配架构的 libnode.so'],
            capabilitySummary: 'Android 端：$reason',
            note: reason,
            canConfigurePath: true,
          );
        }
      }
    }

    if (customNode.isNotEmpty && File(customNode).existsSync()) {
      return RuntimeEnvItem(
        id: 'node',
        name: 'Node.js (CatVod)',
        category: '外部按需依赖',
        available: true,
        platform: platform,
        requiredFor: 'CatVod 猫源与 drpy-node 扩展脚本',
        binaryPath: customNode,
        version: '沙箱已安装 (${p.basename(customNode)})',
        installedItems: const ['沙箱 libnode.so / Node 动态库', 'CatVod 猫源 (index.js)', 'drpy-node (DS) 本地扩展'],
        capabilitySummary: 'Android 端：已在沙箱就绪 ${p.basename(customNode)}，可直接加载猫源与 drpy-node 规则。',
        note: '已从外部安装包或本地文件载入沙箱运行时',
        canConfigurePath: true,
        canUninstall: RuntimeEnvUninstaller.hasSandboxArtifact('node', binaryPath: customNode),
      );
    }

    return const RuntimeEnvItem(
      id: 'node',
      name: 'Node.js (CatVod)',
      category: '外部按需依赖',
      available: false,
      platform: 'android',
      requiredFor: 'CatVod 猫源与 drpy-node 扩展脚本',
      missingItems: ['nodejs-mobile (libnode.so)'],
      capabilitySummary: 'Android 端：未安装 nodejs-mobile（约 57MB，支持 arm64-v8a / armeabi-v7a）。可点击下方「下载并安装」拉取 v18.20.4，或「从文件安装」导入 .zip / libnode.so。',
      note: '尚未安装沙箱 Node.js 运行时，可通过外部插件按需下载或从本地文件导入',
      canConfigurePath: true,
    );
  }
}
