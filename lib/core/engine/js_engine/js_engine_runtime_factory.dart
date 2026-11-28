import 'dart:convert';
import 'dart:io';
import 'package:flutter_js/flutter_js.dart';
import '../../../domain/models/rule.dart';
import '../bridge/js_code_sanitizer.dart';

/// QuickJS 运行时创建与规则元数据/生命周期辅助工具
class JsEngineRuntimeFactory {
  JsEngineRuntimeFactory._();

  /// 创建带安全 C 栈上限的 JS 运行时
  ///
  /// 关键修复：flutter_js 在 Android 上默认将 QuickJS stackSize 设为 1MB，
  /// 大于 DartWorker 后台线程实际剩余可用 pthread 栈 (~400~512KB)。
  /// 注意：flutter_js 预编译原生库未导出 jsSetMemoryLimit 符号，切勿传 memoryLimit。
  static JavascriptRuntime createSafeJsRuntime() {
    if (Platform.isAndroid) {
      final rt = QuickJsRuntime2(stackSize: 160 * 1024);
      rt.enableHandlePromises();
      return rt;
    }
    if (Platform.isWindows || Platform.isLinux) {
      final rt = QuickJsRuntime2(stackSize: 256 * 1024);
      rt.enableHandlePromises();
      return rt;
    }
    return getJavascriptRuntime(xhr: false);
  }

  static Map<String, dynamic> buildSafeRuleMap(HikerRule rule) {
    return {
      'id': rule.id,
      'title': rule.title,
      'author': rule.author,
      'version': rule.version,
      'url': rule.url,
      'col_type': rule.colType,
      'type': rule.type,
      'group': rule.group,
      'class_name': rule.className,
      'class_url': rule.classUrl,
      'find_rule': rule.findRule,
      'detail_find_rule': rule.detailFindRule,
      'search_url': rule.searchUrl,
      'search_find': rule.searchFind,
      'searchFind': rule.searchFind,
      'searchfind': rule.searchFind,
      'detail_find': rule.detailFindRule,
      'sdetail_find_rule': rule.sdetailFindRule,
      'sdetail_find': rule.sdetailFindRule,
      'prerule': rule.preRule,
      'preRule': rule.preRule,
      'ua': rule.ua,
      'icon': rule.icon,
      'source_json': rule.sourceJson,
      'sourceJson': rule.sourceJson,
    };
  }

  static const String clearModuleCachesScript = '''
    (function() {
      var g = (typeof globalThis !== 'undefined') ? globalThis : (typeof global !== 'undefined' ? global : this);
      if (g && g.__moduleCache) {
        var targets = {Main:1, main:1, sou:1, search:1, home:1, erji:1, detail:1, sdetail:1, '二级':1, '详情':1};
        for (var k in g.__moduleCache) {
          var tail = k.indexOf('@') >= 0 ? k.slice(k.lastIndexOf('@') + 1) : k;
          tail = tail.replace(/^hiker:\\/\\/page\\//, '').replace(/\\.js\$/, '');
          if (targets[tail]) delete g.__moduleCache[k];
        }
      }
    })();
  ''';

  static void clearModuleCaches(JavascriptRuntime jsRuntime) {
    try {
      jsRuntime.evaluate(clearModuleCachesScript);
    } catch (_) {}
  }

  static void dispatchLifecycleEvent(
    JavascriptRuntime jsRuntime,
    String event,
  ) {
    try {
      final safeEvent = JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(event));
      jsRuntime.evaluate('''
        (function() {
          try {
            var g = typeof globalThis !== 'undefined' ? globalThis : (typeof window !== 'undefined' ? window : this);
            if (g && typeof g.__dispatchLifecycleEvent === 'function') {
              g.__dispatchLifecycleEvent($safeEvent);
            }
          } catch (_) {}
        })();
      ''');
    } catch (_) {}
  }
}
