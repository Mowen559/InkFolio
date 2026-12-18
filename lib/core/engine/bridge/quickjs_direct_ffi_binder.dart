import 'package:flutter_js/flutter_js.dart';

/// QuickJsRuntime2 直接 FFI 函数挂载工具
///
/// 绕过 `sendMessage` 的字符串 + JSON 往返限制，将接受/返回 `Uint8List`（自动映射为 JS `ArrayBuffer`）、
/// 原生标量与 `Map` 的 Dart 回调函数直接挂载到 `globalThis`（非 QuickJsRuntime2 环境静默跳过）。
class QuickJsDirectFfiBinder {
  QuickJsDirectFfiBinder._();

  /// 当前运行时是否支持 Dart Uint8List ↔ JS ArrayBuffer 直接 FFI 绑定
  static bool isSupported(JavascriptRuntime jsRuntime) => jsRuntime is QuickJsRuntime2;

  /// 将 [fn] 直接挂载到 `globalThis[name]`；不支持时返回 false
  static bool bindGlobalFunction(
    JavascriptRuntime jsRuntime,
    String name,
    Function fn,
  ) {
    if (jsRuntime is! QuickJsRuntime2) return false;
    try {
      var setter = jsRuntime.localContext['__dcDirectFfiSetter'];
      if (setter is! JSInvokable) {
        setter = jsRuntime
            .evaluate(
              '(key, val) => { globalThis[key] = function() { return val.apply(undefined, arguments); }; }',
            )
            .rawResult;
        if (setter is JSInvokable) {
          jsRuntime.localContext['__dcDirectFfiSetter'] = setter;
        }
      }
      if (setter is! JSInvokable) return false;
      setter.invoke([name, fn]);
      return true;
    } catch (_) {
      return false;
    }
  }
}
