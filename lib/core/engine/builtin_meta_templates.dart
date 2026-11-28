import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/foundation.dart';
import '../../domain/models/rule.dart';

/// 内置元模板虚拟注册表 (Builtin Meta-Template Registry)
/// 
/// 负责为海阔视界复杂生态提供开箱即用的底层元模板库（如《模板·Q》等）。
/// 解决壳规则跨规则 require ("hiker://page/auto?rule=模板·Q") 时对本地规则的强依赖问题，
/// 无论用户是否手动导入《模板·Q》，底层均可提供 0ms 原生解析支持。
class BuiltinMetaTemplateRegistry {
  BuiltinMetaTemplateRegistry._();
  static final BuiltinMetaTemplateRegistry instance = BuiltinMetaTemplateRegistry._();

  final Map<String, HikerRule> _templatesByTitle = {};
  final Map<String, String> _pageCodeCache = {}; // key: "${title}@${path}"
  final Map<String, Map<String, dynamic>> _pageObjectCache = {}; // key: "${title}@${path}"
  bool _isInitialized = false;

  bool get isInitialized => _isInitialized;

  /// 确保内置元模板库已完全初始化
  Future<void> ensureInitialized({String? assetPath, String? assetContent}) async {
    if (_isInitialized) return;

    final targetAsset = assetPath ?? 'assets/rules/moban_q.json';
    String? content = assetContent;

    // 1. 优先尝试从 Flutter rootBundle 加载（关闭 stringCache 避免缺失资源污染跨 Zone 测试上下文）
    try {
      content ??= await rootBundle.loadString(targetAsset, cache: false);
    } catch (_) {
      // 2. 环境回落：在单元测试或纯命令行环境中通过本地文件系统加载
      try {
        final possiblePaths = [
          targetAsset,
          'deepcloud-mobile/$targetAsset',
          '../$targetAsset',
          'deepcloud-mobile/test/moban_q_dump.json',
          'test/moban_q_dump.json',
        ];
        for (final p in possiblePaths) {
          final file = File(p);
          if (file.existsSync()) {
            content = await file.readAsString();
            break;
          }
        }
      } catch (e) {
        debugPrint('[BuiltinMetaTemplateRegistry] 本地文件加载失败: $e');
      }
    }

    if (content != null && content.isNotEmpty) {
      try {
        final Map<String, dynamic> jsonMap = jsonDecode(content);
        final rule = HikerRule.fromJson(jsonMap);
        registerTemplate(rule);
        _isInitialized = true;
        debugPrint('[BuiltinMetaTemplateRegistry] 成功注册元模板: ${rule.title}, 包含 ${_templatesByTitle.length} 个模板');
      } catch (e) {
        debugPrint('[BuiltinMetaTemplateRegistry] 解析元模板 JSON 失败: $e');
      }
    }
  }

  /// 同步初始化（适用于不需要异步等待的单元测试场景，直接从本地文本或文件同步载入）
  void initSyncFromFile(String filePath) {
    try {
      final file = File(filePath);
      if (file.existsSync()) {
        final content = file.readAsStringSync();
        final Map<String, dynamic> jsonMap = jsonDecode(content);
        final rule = HikerRule.fromJson(jsonMap);
        registerTemplate(rule);
        _isInitialized = true;
      }
    } catch (e) {
      debugPrint('[BuiltinMetaTemplateRegistry] 同步加载元模板失败: $e');
    }
  }

  /// 注册一个元模板
  void registerTemplate(HikerRule rule) {
    _templatesByTitle[rule.title] = rule;

    // 解析并缓存 pages
    if (rule.pages != null && rule.pages!.isNotEmpty) {
      try {
        dynamic parsed = jsonDecode(rule.pages!);
        if (parsed is List) {
          for (final item in parsed) {
            if (item is Map) {
              final path = item['path']?.toString() ?? '';
              final name = item['name']?.toString() ?? '';
              final title = item['title']?.toString() ?? '';
              final code = item['rule']?.toString() ?? '';

              final pageMap = {
                'path': path.isNotEmpty ? path : (name.isNotEmpty ? name : title),
                'name': name.isNotEmpty ? name : path,
                'title': title,
                'rule': code,
              };

              // 多别名索引以保证最高命中率
              if (path.isNotEmpty) {
                _pageCodeCache['${rule.title}@$path'] = code;
                _pageObjectCache['${rule.title}@$path'] = pageMap;
              }
              if (name.isNotEmpty && name != path) {
                _pageCodeCache['${rule.title}@$name'] = code;
                _pageObjectCache['${rule.title}@$name'] = pageMap;
              }
              if (title.isNotEmpty && title != path && title != name) {
                _pageCodeCache['${rule.title}@$title'] = code;
                _pageObjectCache['${rule.title}@$title'] = pageMap;
              }
            }
          }
        }
      } catch (e) {
        debugPrint('[BuiltinMetaTemplateRegistry] 解析 pages 失败: $e');
      }
    }
  }

  /// 判断是否为已注册的内置元模板
  bool isBuiltinTemplate(String title) {
    return _templatesByTitle.containsKey(title);
  }

  /// 根据规则标题获取内置元模板规则实体
  HikerRule? findTemplate(String title) {
    return _templatesByTitle[title];
  }

  /// 查找指定模板和路径的页面代码 (0ms 内存同步直查)
  String? findPageCode(String ruleTitle, String pagePathOrName) {
    final key = '$ruleTitle@$pagePathOrName';
    if (_pageCodeCache.containsKey(key)) {
      return _pageCodeCache[key];
    }

    // 容错：如果以 '#' 开头或未以 '#' 开头，互换检索
    if (pagePathOrName.startsWith('#')) {
      final stripped = pagePathOrName.substring(1);
      final altKey = '$ruleTitle@$stripped';
      if (_pageCodeCache.containsKey(altKey)) {
        return _pageCodeCache[altKey];
      }
    } else {
      final hashedKey = '$ruleTitle@#$pagePathOrName';
      if (_pageCodeCache.containsKey(hashedKey)) {
        return _pageCodeCache[hashedKey];
      }
    }

    return null;
  }

  /// 查找指定模板和路径的页面完整对象 (包含 path, name, rule)
  Map<String, dynamic>? findPageObject(String ruleTitle, String pagePathOrName) {
    final key = '$ruleTitle@$pagePathOrName';
    if (_pageObjectCache.containsKey(key)) {
      return _pageObjectCache[key];
    }

    if (pagePathOrName.startsWith('#')) {
      final stripped = pagePathOrName.substring(1);
      final altKey = '$ruleTitle@$stripped';
      if (_pageObjectCache.containsKey(altKey)) {
        return _pageObjectCache[altKey];
      }
    } else {
      final hashedKey = '$ruleTitle@#$pagePathOrName';
      if (_pageObjectCache.containsKey(hashedKey)) {
        return _pageObjectCache[hashedKey];
      }
    }

    return null;
  }
}
