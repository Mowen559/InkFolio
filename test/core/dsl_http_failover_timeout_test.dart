import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_http_failover.dart';

void main() {
  group('DslHttpFailover.resolveTimeoutMs', () {
    test('falls back to 8000ms for single candidate and 2800ms for multi candidates', () {
      expect(DslHttpFailover.resolveTimeoutMs(const {}, 1), equals(8000));
      expect(DslHttpFailover.resolveTimeoutMs(const {}, 3), equals(2800));
    });

    test('treats non-positive or invalid timeoutMs as fallback instead of 0ms', () {
      expect(DslHttpFailover.resolveTimeoutMs({'timeoutMs': 0}, 1), equals(8000));
      expect(DslHttpFailover.resolveTimeoutMs({'timeoutMs': -100}, 2), equals(2800));
      expect(DslHttpFailover.resolveTimeoutMs({'timeoutMs': 'abc'}, 1), equals(8000));
    });

    test('honors explicit positive timeoutMs', () {
      expect(DslHttpFailover.resolveTimeoutMs({'timeoutMs': 12000}, 1), equals(12000));
      expect(DslHttpFailover.resolveTimeoutMs({'timeoutMs': '4500'}, 3), equals(4500));
    });
  });
}
