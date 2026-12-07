import 'shims/cookie_fetch_shim.dart';
import 'shims/dom_and_media_shim.dart';
import 'shims/host_bridge_shim.dart';
import 'shims/java_chaquopy_shim.dart';
import 'shims/lifecycle_and_proxy_shim.dart';
import 'shims/network_helpers_shim.dart';
import 'shims/python_hiker_shim.dart';

/// 海阔视界 JavaScript 核心垫片与环境扩展层 (HikerJsShims)
///
/// 专职负责：
/// 1. 全局 Session CookieJar 会话镜像与管理 (getCookie / setCookie / fetchCookie)；
/// 2. 网络请求与信封协议拦截 (支持 withHeaders: true 标准响应信封结构，杜绝解析空指针)；
/// 3. 海阔视界内置伪协议 (hiker://page, hiker://home@, hiker://files 等) 同步分流；
/// 4. 聚合 DOM/XPath、生命周期、PythonHiker 与 Chaquopy 虚拟沙箱垫片。
class HikerJsShims {
  /// 生成 Cookie 管理与带有信封包装能力的 fetch/request 垫片脚本
  static String getCookieAndFetchEnvelopeShim() {
    final buffer = StringBuffer()
      ..writeln('(function(global) {')
      ..writeln(HikerCookieFetchShim.build())
      ..writeln(HikerNetworkHelpersShim.build())
      ..writeln(HikerDomAndMediaShim.build())
      ..writeln(HikerLifecycleAndProxyShim.build())
      ..writeln(HikerPythonHikerShim.build())
      ..writeln(HikerHostBridgeShim.build())
      ..writeln(HikerJavaChaquopyShim.build())
      ..writeln('if (typeof HikerCoreShim !== "undefined") HikerCoreShim.attachJavaCapabilityBridge(global);')
      ..writeln(
        "})(typeof globalThis !== 'undefined' ? globalThis : (typeof window !== 'undefined' ? window : this));",
      );
    return buffer.toString();
  }
}
