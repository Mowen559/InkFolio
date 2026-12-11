import 'dart:io';
import 'package:flutter/services.dart';
import 'runtime_env_models.dart';

typedef IosPythonChecker = Future<bool> Function();

/// Android / iOS / HarmonyOS (`ohos`) / Web 等受限与特定平台运行环境探测辅助
class RuntimeEnvPlatformProbes {
  RuntimeEnvPlatformProbes._();

  static const MethodChannel _iosPythonChannel = MethodChannel('deepcloud/ios_python_env');

  static Future<bool> defaultIosPythonCheck() async {
    if (!Platform.isIOS) return false;
    try {
      final path = await _iosPythonChannel.invokeMethod<String>('prepareEnv', {'workingDir': ''});
      return path != null && path.trim().isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  static RuntimeEnvItem buildRestrictedPythonItem({
    required String plat,
    required bool iosBundleReady,
  }) {
    if (plat == 'android') {
      return RuntimeEnvItem(
        id: 'python',
        name: 'Python 运行时',
        category: '移动端内置环境',
        available: true,
        platform: plat,
        requiredFor: 'TVBox .py 扩展与 Python 规则',
        binaryPath: '',
        version: '内置 (3.12)',
        installedItems: const ['内置持久化 Python 运行时', '标准网络与正则/JSON/SSL', 'TVBox .py 轻量规则调度'],
        capabilitySummary: 'Android 端：已内置持久化脚本环境可直接跑常规 .py 规则；受移动系统限制不支持本机 pip 编译二进制轮子，如需重型桌面三方库可配置局域网桌面 Python 远端执行。',
        note: '已内置基础脚本运行时；未安装扩展三方库时仅支持标准库或自定义远端执行器。',
        canDownloadLocal: false,
      );
    }
    if (plat == 'ios') {
      return RuntimeEnvItem(
        id: 'python',
        name: 'Python 运行时',
        category: '移动端内置环境',
        available: iosBundleReady,
        platform: plat,
        requiredFor: 'TVBox .py 扩展与 Python 规则',
        binaryPath: '',
        version: iosBundleReady ? '内置 (3.12)' : '',
        installedItems: iosBundleReady ? const ['内置 Python Core', '标准库 HTTP/JSON 解析'] : const [],
        missingItems: iosBundleReady ? const [] : const ['python.bundle'],
        capabilitySummary: iosBundleReady
            ? 'iOS 端：内置 Python Core 可执行基础规则；受 iOS 沙箱限制无法加载外部动态库或安装 pip 轮子。'
            : 'iOS 端：未检测到内置 python.bundle 资源包（需构建打包随附或配置桌面端远端执行器）。',
        note: iosBundleReady
            ? '已内置基础脚本运行时；未安装扩展三方库时仅支持标准库或自定义远端执行器。'
            : 'python.bundle 未就绪，建议使用远端 Python 执行器。',
        canDownloadLocal: false,
      );
    }
    if (plat == 'ohos') {
      return const RuntimeEnvItem(
        id: 'python',
        name: 'Python 运行时',
        category: '系统边界受限',
        available: false,
        platform: 'ohos',
        requiredFor: 'TVBox .py 扩展与 Python 规则',
        missingItems: ['远端 Python 执行器'],
        capabilitySummary: 'HarmonyOS 鸿蒙端：受鸿蒙应用沙箱与签名策略限制，暂不支持本机安装桌面 Python 二进制或外部解释器；请在“代码环境配置”接入局域网桌面端远端执行器。',
        note: '鸿蒙沙箱暂不支持本地 Python 二进制，请使用远端执行器。',
        canDownloadLocal: false,
      );
    }
    return RuntimeEnvItem(
      id: 'python',
      name: 'Python 运行时',
      category: '外部按需依赖',
      available: false,
      platform: plat,
      requiredFor: 'TVBox .py 爬虫与海阔 Python RPC',
      note: '$plat 系统沙箱禁止外部 Python 子进程，请使用桌面端或配置远端执行器。',
      canDownloadLocal: false,
    );
  }

  static RuntimeEnvItem buildRestrictedNodeItem(String plat) {
    final label = RuntimeEnvItem.formatPlatformLabel(plat);
    final summary = switch (plat) {
      'ios' => '$label：受 iOS 沙箱与签名策略限制，禁止下载运行未签名动态库 (.so/.dylib) 与 JIT，暂不支持本地 Node Worker，请改用局域网桌面端远端执行。',
      'ohos' => '$label：鸿蒙 NEXT 应用沙箱禁止直接加载未签名三方二进制且无原生长驻 JS 宿主机，暂不支持本地 Node Worker，请改用局域网桌面端远端执行。',
      _ => '$label：浏览器/受限沙箱环境不支持启动本地 Node 子进程，请改用桌面端或配置远端执行器。',
    };
    return RuntimeEnvItem(
      id: 'node',
      name: 'Node.js (CatVod)',
      category: '系统边界受限',
      available: false,
      platform: plat,
      requiredFor: 'CatVod 猫源与 drpy-node 扩展脚本',
      missingItems: const ['远端 Node 执行器'],
      capabilitySummary: summary,
      note: '$label不支持本地 Node 二进制运行，建议使用远端执行器或桌面端。',
      canDownloadLocal: false,
    );
  }

  static RuntimeEnvItem buildRestrictedJavaItem(String plat) {
    final label = RuntimeEnvItem.formatPlatformLabel(plat);
    final summary = switch (plat) {
      'ohos' => '$label：HarmonyOS NEXT 不支持本机 JVM 或移动端 DEX 插件加载，请使用局域网协同或远端执行。',
      'ios' => '$label：受 iOS 系统限制不支持本地 JVM 与 Android .jar 字节码加载，建议使用远端执行器。',
      _ => '$label：当前平台受系统限制不支持本地 Java 与 .jar 运行，建议使用远端执行器。',
    };
    return RuntimeEnvItem(
      id: 'java',
      name: 'Java / Jar 运行时',
      category: '系统边界受限',
      available: false,
      platform: plat,
      requiredFor: '桌面 Java 工具 & Android TVBox .jar',
      capabilitySummary: summary,
      note: '当前平台受系统限制不支持本地 Java 与 .jar 运行，建议使用远端执行器。',
      canDownloadLocal: false,
    );
  }

  static RuntimeEnvItem buildRestrictedMagnetItem({
    required String plat,
    required String endpoint,
    required bool daemonHealthy,
    required int trackerCnt,
  }) {
    final label = RuntimeEnvItem.formatPlatformLabel(plat);
    return RuntimeEnvItem(
      id: 'magnet',
      name: '磁力解析引擎 (Magnet)',
      category: '外部按需依赖',
      available: daemonHealthy,
      platform: plat,
      requiredFor: 'magnet:// 边下边播与 Torrent 解析',
      binaryPath: daemonHealthy ? endpoint : '',
      version: daemonHealthy ? 'HTTP 在线' : '',
      installedItems: [if (daemonHealthy) 'HTTP 守护 ($endpoint)'],
      missingItems: daemonHealthy ? const [] : const ['局域网 HTTP 磁力守护'],
      capabilitySummary: '$label：系统沙箱禁止运行本地 BT 二进制，请连接局域网或 NAS 上的 Torrest / rqbit HTTP 守护 ($endpoint)。',
      note: daemonHealthy ? 'HTTP 在线: $endpoint' : '未检测到 HTTP 守护 ($endpoint)，请配置局域网守护服务地址',
      canConfigurePath: false,
      canDownloadLocal: false,
      canConfigureEndpoint: true,
      extras: {
        'isAndroid': false,
        'isRestrictedMobile': true,
        'archLabel': plat == 'ohos' ? 'HarmonyOS' : plat,
        'btArchLabel': '远端 HTTP',
        'thunderAvailable': false,
        'thunderStatusText': '仅 Android 原生支持',
        'openBtAvailable': daemonHealthy,
        'openBtStatusText': daemonHealthy ? 'HTTP 在线' : '仅支持局域网/远端 HTTP 守护',
        'trackerCount': trackerCnt,
        'trackerNote': trackerCnt > 0 ? '已加载 $trackerCnt 个加速节点' : '未拉取外部 Tracker 订阅',
      },
    );
  }
}
