import 'package:deepcloud_mobile/core/engine/bridge/sync_fetch_chunk_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() => SyncFetchChunkStore.clear());

  test('超过 256 KiB 的正文必须走分块通道', () {
    final body = 'A' * (300 * 1024);
    expect(SyncFetchChunkStore.needsChunking(body), isTrue);
    final envelope = SyncFetchChunkStore.enqueue(body);
    expect(envelope['__syncChunked'], isTrue);
    expect(envelope['len'], body.length);
    expect(envelope['parts'], greaterThan(1));
    expect(envelope['parts'], (body.length / SyncFetchChunkStore.chunkBytes).ceil());
  });

  test('逐块取回可无损拼回原始正文（含中文与 JSON 尾部）', () {
    const head = '<html><body>';
    const tail = r'{"loader":"$R[10]","title":"尾部分片"}</body></html>';
    final body = head + '中' * (200 * 1024) + tail;
    final envelope = SyncFetchChunkStore.enqueue(body);
    final token = envelope['token'] as String;
    final parts = envelope['parts'] as int;

    final joined = StringBuffer();
    for (var i = 0; i < parts; i++) {
      final slice = SyncFetchChunkStore.slice(token, i);
      expect(slice, isNotNull);
      joined.write(slice);
    }
    final rebuilt = joined.toString();
    expect(rebuilt.length, body.length);
    expect(rebuilt, body);
    expect(rebuilt.endsWith(tail), isTrue, reason: '尾部 loader JSON 必须完整保留');
    expect(SyncFetchChunkStore.reassemble(token), body);
  });

  test('短正文不分块，保持单次回传', () {
    final body = 'x' * 1024;
    expect(SyncFetchChunkStore.needsChunking(body), isFalse);
  });

  test('失效 token 与越界索引返回 null，绝不静默返回空串伪装成功', () {
    final envelope = SyncFetchChunkStore.enqueue('y' * (200 * 1024));
    final token = envelope['token'] as String;
    expect(SyncFetchChunkStore.slice('not-exist', 0), isNull);
    expect(SyncFetchChunkStore.slice(token, 9999), isNull);
    expect(SyncFetchChunkStore.describe('not-exist'), isNull);
  });

  test('解析 JS 侧分块请求', () {
    final a = SyncFetchChunkStore.parseRequest('{"token":"t1","index":3}');
    expect(a.token, 't1');
    expect(a.index, 3);
    final b = SyncFetchChunkStore.parseRequest({'token': 't2', 'index': 0});
    expect(b.token, 't2');
    expect(b.index, 0);
    final bad = SyncFetchChunkStore.parseRequest('oops');
    expect(bad.token, isNull);
    expect(bad.index, -1);
  });

  test('入队超过上限时淘汰最旧响应，避免内存堆积', () {
    final tokens = <String>[];
    for (var i = 0; i < SyncFetchChunkStore.maxEntries + 2; i++) {
      final env = SyncFetchChunkStore.enqueue('z' * (200 * 1024));
      tokens.add(env['token'] as String);
    }
    expect(SyncFetchChunkStore.slice(tokens.first, 0), isNull);
    expect(SyncFetchChunkStore.slice(tokens.last, 0), isNotNull);
  });
}
