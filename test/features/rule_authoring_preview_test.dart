import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/rules/authoring/authoring_preview.dart';
import 'package:deepcloud_mobile/core/rules/authoring/authoring_run_store.dart';

void main() {
  final rule = {'title': 'preview', 'url': 'hiker://empty', 'find_rule': 'js: setResult([]);'};
  test('A23 无消费者是已发布受阻，不是已渲染', () {
    final c = AuthoringPreview(AuthoringRunStore());
    final p = c.publish(channel: 'hiker', rule: rule);
    expect(p.report['preview']['phase'], 'published');
    expect(p.report['stages']['preview']['status'], 'blocked');
    expect(p.report['persisted'], false);
  });
  test('A24 received之后才允许rendered，对应阶段映射固定', () {
    final c = AuthoringPreview(AuthoringRunStore());
    final p = c.publish(channel: 'hiker', rule: rule, hasConsumer: true);
    expect(c.ack(p.run.runId, revision: p.revision, contentHash: p.run.contentHash, phase: 'rendered'), false);
    expect(c.ack(p.run.runId, revision: p.revision, contentHash: p.run.contentHash, phase: 'received'), true);
    expect(p.report['stages']['preview']['status'], 'running');
    expect(c.ack(p.run.runId, revision: p.revision, contentHash: p.run.contentHash, phase: 'rendered', mode: 'fixture'),
        true);
    expect(p.report['stages']['preview']['status'], 'passed');
    expect(p.report['preview']['rendererMode'], 'fixture');
  });
  test('A24 旧ACK和错hash不覆盖新版本', () {
    final c = AuthoringPreview(AuthoringRunStore());
    final a = c.publish(channel: 'hiker', rule: rule);
    final b = c.publish(channel: 'hiker', rule: {...rule, 'version': 2});
    expect(a.report['preview']['phase'], 'superseded');
    expect(c.ack(a.run.runId, revision: a.revision, contentHash: a.run.contentHash, phase: 'received'), false);
    expect(c.ack(b.run.runId, revision: b.revision, contentHash: 'wrong', phase: 'received'), false);
    expect(b.report['preview']['phase'], 'published');
  });
  test('重复预览requestId不会重发，运行异常只标预览失败', () {
    final c = AuthoringPreview(AuthoringRunStore());
    final a = c.publish(channel: 'dsl', rule: rule, requestId: 'same');
    final b = c.publish(channel: 'dsl', rule: rule, requestId: 'same');
    expect(b.fresh, false);
    expect(a.run.runId, b.run.runId);
    c.ack(a.run.runId, revision: a.revision, contentHash: a.run.contentHash, phase: 'received');
    c.ack(a.run.runId, revision: a.revision, contentHash: a.run.contentHash, phase: 'failed', error: 'render error');
    expect(a.report['stages']['preview']['status'], 'failed');
    expect(a.report['stages']['persistence']['status'], 'not_run');
  });
}
