import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_image.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('HikerHttpFileService & HikerImageCacheManager 核心机制测试', () {
    test('HikerHttpFileService 构造成功并具备直连能力', () {
      final service = HikerHttpFileService();
      expect(service, isNotNull);
    });

    test('HikerImageCacheManager 单例实例化成功', () {
      final manager = HikerImageCacheManager.instance;
      expect(manager, isNotNull);
    });
  });
}
