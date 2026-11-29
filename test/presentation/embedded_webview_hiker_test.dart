import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/presentation/components/webview/embedded_webview_scripts.dart';

void main() {
  group('EmbeddedWebviewScripts 海阔视界双向通信协议对齐测试', () {
    test('1. 包含完整 window.hiker 契约与方法导出', () {
      final script = EmbeddedWebviewScripts.bridgeAndSniffHook;

      // 验证 window.hiker 挂载与别名
      expect(script.contains('window.hiker = bridge'), isTrue);
      expect(script.contains('window.fy_bridge_app = bridge'), isTrue);
      expect(script.contains('window.fba = bridge'), isTrue);

      // 验证海阔生态高阶核心方法（兼容 bridge.xxx = bridge.xxx || function(...) 幂等挂载）
      expect(script.contains('bridge.evalPrivateJs ='), isTrue);
      expect(script.contains('hikerBridgeEvalPrivateJs'), isTrue);
      expect(script.contains('bridge.open ='), isTrue);
      expect(script.contains('hikerBridgeOpen'), isTrue);
      expect(script.contains('bridge.putVar = function'), isTrue);
      expect(script.contains('bridge.getVar ='), isTrue);
      expect(script.contains('bridge.openMedia ='), isTrue);
    });

    test('2. 包含 XHR / Fetch 媒体流嗅探守卫', () {
      final script = EmbeddedWebviewScripts.bridgeAndSniffHook;
      expect(script.contains('hikerBridgeSniffMedia'), isTrue);
      expect(script.contains('m3u8'), isTrue);
      expect(script.contains('mp4'), isTrue);
    });

    test('3. wrapUserScript 安全隔离包裹', () {
      const userJs = "console.log('hello hiker');";
      final wrapped = EmbeddedWebviewScripts.wrapUserScript(userJs);
      expect(wrapped.contains(userJs), isTrue);
      expect(wrapped.contains('try {'), isTrue);
      expect(wrapped.contains('catch(e) {'), isTrue);
    });
  });
}
