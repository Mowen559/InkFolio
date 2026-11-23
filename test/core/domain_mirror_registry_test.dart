import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/network/domain_mirror_registry.dart';

void main() {
  setUp(() {
    DomainMirrorRegistry.clear();
  });

  group('DomainMirrorRegistry 动态域名镜像与自愈中枢测试', () {
    test('1. 镜像注册与候选 URL 生成顺序正确', () {
      DomainMirrorRegistry.registerMirrors('origin.com', [
        'mirror1.com',
        'mirror2.com',
      ]);

      expect(DomainMirrorRegistry.getMirrors('origin.com'), ['mirror1.com', 'mirror2.com']);

      final candidates = DomainMirrorRegistry.resolveCandidateUrls('https://origin.com/api/v1/search?q=test');
      expect(candidates, [
        'https://origin.com/api/v1/search?q=test',
        'https://mirror1.com/api/v1/search?q=test',
        'https://mirror2.com/api/v1/search?q=test',
      ]);
    });

    test('2. 镜像晋升后自动优先排在首位', () {
      DomainMirrorRegistry.registerMirrors('origin.com', [
        'mirror1.com',
        'mirror2.com',
      ]);

      // 模拟 mirror2.com 探活成功并晋升
      DomainMirrorRegistry.promoteMirror('origin.com', 'mirror2.com');
      expect(DomainMirrorRegistry.getPromotedMirror('origin.com'), 'mirror2.com');

      final candidates = DomainMirrorRegistry.resolveCandidateUrls('https://origin.com/detail/123');
      expect(candidates.first, 'https://mirror2.com/detail/123');
      expect(candidates.contains('https://origin.com/detail/123'), isTrue);
    });

    test('3. 镜像连续失败后自动降级与取消晋升', () {
      DomainMirrorRegistry.registerMirrors('origin.com', ['mirror1.com']);
      DomainMirrorRegistry.promoteMirror('origin.com', 'mirror1.com');

      // 连续 2 次失败
      DomainMirrorRegistry.recordFailure('mirror1.com');
      DomainMirrorRegistry.recordFailure('mirror1.com');

      // 晋升状态被自动移除
      expect(DomainMirrorRegistry.getPromotedMirror('origin.com'), isNull);

      // 故障节点不再作为候选
      final candidates = DomainMirrorRegistry.resolveCandidateUrls('https://origin.com/list');
      expect(candidates, ['https://origin.com/list']);
    });
  });
}
