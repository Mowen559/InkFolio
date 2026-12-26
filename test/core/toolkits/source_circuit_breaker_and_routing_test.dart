import 'package:deepcloud_mobile/core/toolkits/source_circuit_breaker.dart';
import 'package:deepcloud_mobile/core/toolkits/toolkit_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    SourceCircuitBreaker.instance.resetAll();
  });

  test('SourceCircuitBreaker 连续失败 2 次冷却 60 秒，成功立即恢复', () {
    final br = SourceCircuitBreaker.instance;
    final t0 = DateTime(2026, 12, 21, 15, 0, 0);

    expect(br.isOpen('s1', now: t0), isFalse);
    br.recordFailure('s1', now: t0);
    expect(br.isOpen('s1', now: t0), isFalse);
    expect(br.failureCountOf('s1'), 1);

    br.recordFailure('s1', now: t0);
    expect(br.isOpen('s1', now: t0), isTrue);
    expect(br.isOpen('s1', now: t0.add(const Duration(seconds: 30))), isTrue);
    expect(br.isOpen('s1', now: t0.add(const Duration(seconds: 61))), isFalse);

    br.recordSuccess('s1');
    expect(br.failureCountOf('s1'), 0);
    expect(br.isOpen('s1', now: t0), isFalse);
  });

  test('ToolkitResourceEntry.supportsAudioRoute 精确匹配平台与动作且兼容旧数据', () {
    const probed = ToolkitResourceEntry(
      id: 'lx_kw_only',
      kind: 'audio_custom_script',
      domain: 'audio',
      title: '酷我专用',
      supportedPlatforms: ['kw'],
      supportedActions: ['musicUrl'],
    );
    expect(probed.supportsAudioRoute(sourceTag: 'kw', action: 'musicUrl'), isTrue);
    expect(probed.supportsAudioRoute(sourceTag: 'wy', action: 'musicUrl'), isFalse);
    expect(probed.supportsAudioRoute(sourceTag: 'kw', action: 'lyric'), isFalse);

    const legacy = ToolkitResourceEntry(
      id: 'lx_legacy',
      kind: 'audio_custom_script',
      domain: 'audio',
      title: '未握手旧脚本',
    );
    expect(legacy.supportsAudioRoute(sourceTag: 'wy', action: 'lyric'), isTrue);
  });
}
