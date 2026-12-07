import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/bridge/pc_jvm_reflect_bridge.dart';

void main() {
  tearDownAll(() {
    PcJvmReflectBridge.dispose();
  });

  test('PcJvmReflectBridge invokes real JDK Adler32 when local JVM is available', () async {
    if (!PcJvmReflectBridge.isDesktopSupported) return;
    final caps = await PcJvmReflectBridge.invoke({'op': 'capabilities'}, session: 'test_jvm_1');
    if (caps['ok'] != true) {
      // No JRE installed in this environment: graceful unavailability is valid.
      expect(caps['error'], isNotEmpty);
      return;
    }
    expect(caps['value']['nativeJvm'], isTrue);

    final probe = await PcJvmReflectBridge.invoke(
      {'op': 'probe', 'name': 'java.util.zip.Adler32'},
      session: 'test_jvm_1',
    );
    expect(probe['value'], isTrue);

    final loaded = await PcJvmReflectBridge.invoke(
      {'op': 'load', 'name': 'java.util.zip.Adler32'},
      session: 'test_jvm_1',
    );
    final clsHandle = loaded['value']['__javaRef'];
    final inst = await PcJvmReflectBridge.invoke(
      {'op': 'construct', 'handle': clsHandle, 'args': []},
      session: 'test_jvm_1',
    );
    final objHandle = inst['value']['__javaRef'];
    await PcJvmReflectBridge.invoke(
      {'op': 'call', 'handle': objHandle, 'name': 'update', 'args': [[65, 66, 67]]},
      session: 'test_jvm_1',
    );
    final val = await PcJvmReflectBridge.invoke(
      {'op': 'call', 'handle': objHandle, 'name': 'getValue', 'args': []},
      session: 'test_jvm_1',
    );
    expect(val['value'], equals(26017991));
    await PcJvmReflectBridge.close('test_jvm_1');
  });
}
