import 'dart:io';

import 'package:deepcloud_mobile/presentation/components/webview/embedded_webview_scripts.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Windows WebView 生命周期与回调防闪退守卫', () {
    test('EmbeddedWebviewScripts.bridgeAndSniffHook 对重复流嗅探上报进行去重并限制上限', () {
      const script = EmbeddedWebviewScripts.bridgeAndSniffHook;
      expect(script, contains('__dcEmbeddedSniffed'));
      expect(script, contains('__dcEmbeddedSniffCount < 256'));
      expect(
        script,
        contains("typeof window.flutter_inappwebview.callHandler === 'function'"),
      );
      expect(script, contains("callHandler('hikerBridgeSniffMedia', abs)"));
    });

    test('pubspec.yaml 已通过 dependency_overrides 接管本地 flutter_inappwebview_windows', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('flutter_inappwebview_windows:'));
      expect(pubspec, contains('path: packages/flutter_inappwebview_windows'));
    });

    test('flutter_inappwebview_windows 原生层已对异步回调与析构接入 alive_ 存活守卫与事件反注册', () {
      final inAppWebViewH = File(
        'packages/flutter_inappwebview_windows/windows/in_app_webview/in_app_webview.h',
      ).readAsStringSync();
      final inAppWebViewCpp = File(
        'packages/flutter_inappwebview_windows/windows/in_app_webview/in_app_webview.cpp',
      ).readAsStringSync();
      final uccH = File(
        'packages/flutter_inappwebview_windows/windows/in_app_webview/user_content_controller.h',
      ).readAsStringSync();
      final uccCpp = File(
        'packages/flutter_inappwebview_windows/windows/in_app_webview/user_content_controller.cpp',
      ).readAsStringSync().replaceAll('\r\n', '\n');

      expect(inAppWebViewH, contains('std::shared_ptr<std::atomic<bool>> alive_'));
      expect(inAppWebViewH, contains('void unregisterEventHandlers();'));
      expect(uccH, contains('std::shared_ptr<std::atomic<bool>> alive_'));

      // CallJsHandlerCallback 必须先校验 alive_，防止在途 MethodChannel 回复触发 UAF
      expect(
        inAppWebViewCpp,
        contains('callback->defaultBehaviour = [this, alive, callHandlerID]'),
      );
      expect(
        inAppWebViewCpp,
        contains('callback->error = [this, alive, callHandlerID]'),
      );
      expect(inAppWebViewCpp, contains('unregisterEventHandlers();'));
      expect(
        inAppWebViewCpp,
        contains('alive_->store(false, std::memory_order_release);'),
      );

      // UserContentController::addScriptToWebView 判空分支必须早退 return
      expect(
        uccCpp,
        contains('completionHandler(userScript ? userScript->id : "");\n      }\n      return;'),
      );
      expect(
        uccCpp,
        contains('[this, alive, completionHandler, worldName]'),
      );
    });
  });
}
