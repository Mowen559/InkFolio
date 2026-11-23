import 'dart:convert';
import '../database/app_database.dart';
import '../engine/bridge/engine_filesystem_bridge.dart';

/// 海阔视界端侧轻量内置虚拟协议解析器 (HikerVirtualProtocolResolver)
///
/// 解决移动端对 `hiker://` 虚拟协议族的拦截与零网络本地求值：
/// 1. `hiker://empty`：0ms 纯本地响应，避免无效 Socket 建连与报错；
/// 2. `hiker://home` / `hiker://home@<rule>`：本地规则与配置反射；
/// 3. `hiker://assets/*`：内置公共 JS/模板资产本地秒级加载；
/// 4. `hiker://files/*`：沙箱文件与 SQLite 镜像安全直读。
class HikerVirtualProtocolResolver {
  HikerVirtualProtocolResolver._();

  static final Map<String, String> _builtinAssets = {
    'beautify.js': 'window.js_beautify = function(s){return String(s);};',
    'md5.js': '/* builtin md5 stub */',
  };

  /// 注册动态内置资产（可供插件或扩展注入）
  static void registerAsset(String name, String content) {
    _builtinAssets[name.trim()] = content;
  }

  /// 检查目标 URL 是否属于海阔虚拟协议族
  static bool isVirtualProtocol(String url) {
    final trimmed = url.trim();
    return trimmed.startsWith('hiker://') || trimmed.startsWith('file://');
  }

  /// 纯本地解析虚拟协议请求，返回数据载荷与状态码
  static Future<({bool handled, String body, int statusCode})> resolve(
    String url, {
    String? ruleTitle,
  }) async {
    final trimmed = url.trim();
    if (!isVirtualProtocol(trimmed)) {
      return (handled: false, body: '', statusCode: 404);
    }

    // 1. hiker://empty (最核心的空操作占位协议)
    if (trimmed == 'hiker://empty' || trimmed.startsWith('hiker://empty?') || trimmed.startsWith('hiker://empty#')) {
      return (handled: true, body: '', statusCode: 200);
    }

    // 2. hiker://home & hiker://home@<title>
    if (trimmed == 'hiker://home' || trimmed.startsWith('hiker://home?')) {
      final rules = await AppDatabase.instance.getAllRules();
      final list = rules.map((r) => r.toMap()).toList();
      return (handled: true, body: jsonEncode(list), statusCode: 200);
    }
    if (trimmed.startsWith('hiker://home@')) {
      final name = Uri.decodeComponent(trimmed.substring(13).split('?')[0].split('#')[0]);
      final rule = await AppDatabase.instance.getRuleByTitle(name);
      return (handled: true, body: rule != null ? jsonEncode(rule.toMap()) : '{}', statusCode: 200);
    }

    // 3. hiker://assets/*
    if (trimmed.startsWith('hiker://assets/')) {
      final assetName = trimmed.substring(15).split('?')[0].split('#')[0];
      final content = _builtinAssets[assetName] ?? _builtinAssets['$assetName.js'] ?? '';
      return (handled: true, body: content, statusCode: 200);
    }

    // 4. hiker://files/*
    if (trimmed.startsWith('hiker://files/')) {
      final filePath = trimmed.substring(14).split('?')[0].split('#')[0];
      final title = ruleTitle?.trim();
      if (title != null && title.isNotEmpty) {
        final scoped = await AppDatabase.instance.getVar('$title@$filePath');
        if (scoped != null && scoped.isNotEmpty) {
          return (handled: true, body: scoped, statusCode: 200);
        }
      }
      final globalVar = await AppDatabase.instance.getVar(filePath);
      if (globalVar != null && globalVar.isNotEmpty) {
        return (handled: true, body: globalVar, statusCode: 200);
      }
      final file = EngineFileSystemBridge.resolveHikerFile(filePath);
      if (file != null && file.existsSync()) {
        try {
          return (handled: true, body: file.readAsStringSync(), statusCode: 200);
        } catch (_) {}
      }
      return (handled: true, body: '', statusCode: 200);
    }

    return (handled: false, body: '', statusCode: 404);
  }
}
