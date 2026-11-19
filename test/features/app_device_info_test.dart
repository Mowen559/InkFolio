import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/app_device_info_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AppDeviceInfoService Tests', () {
    test('getDeviceInfo returns non-null valid device info even under test fallback', () async {
      final info = await AppDeviceInfoService.instance.getDeviceInfo();

      expect(info, isNotNull);
      expect(info.appName.isNotEmpty, isTrue);
      expect(info.version.isNotEmpty, isTrue);
      expect(info.buildNumber.isNotEmpty, isTrue);
      expect(info.clientVersion.startsWith('v'), isTrue);
      expect(info.osName.isNotEmpty, isTrue);
      expect(info.osVersion.isNotEmpty, isTrue);
      expect(info.deviceBrand.isNotEmpty, isTrue);
      expect(info.deviceModel.isNotEmpty, isTrue);
      expect(info.architecture.isNotEmpty, isTrue);
    });

    test('diagnosticText formats structured markdown-friendly details', () async {
      final info = await AppDeviceInfoService.instance.getDeviceInfo();
      final text = info.diagnosticText;

      expect(text.contains('DeepCloud'), isTrue);
      expect(text.contains('客户端版本: ${info.clientVersion}'), isTrue);
      expect(text.contains('运行环境:'), isTrue);
      expect(text.contains('设备品牌:'), isTrue);
      expect(text.contains('硬件型号:'), isTrue);
    });

    test('shortSummary generates clean compact representation', () async {
      final info = await AppDeviceInfoService.instance.getDeviceInfo();
      expect(info.shortSummary.contains(info.osName), isTrue);
      expect(info.shortSummary.contains(info.deviceBrand), isTrue);
    });
  });
}
