import 'dart:async';
import 'dart:isolate';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/isolate/isolate_sync_rpc_bridge.dart';

void _workerBlockedEntry((SendPort, int, String) args) {
  final (replyPort, port, token) = args;
  final watch = Stopwatch()..start();
  final res = IsolateSyncRpcBridge.callSync(
    port: port,
    token: token,
    op: 'hanging_op',
    payload: const {'wait': true},
  );
  watch.stop();
  replyPort.send((res.handled, res.data, watch.elapsedMilliseconds));
}

void _workerEchoEntry((SendPort, int, String) args) {
  final (replyPort, port, token) = args;
  final res1 = IsolateSyncRpcBridge.callSync(
    port: port,
    token: token,
    op: 'http_fetch',
    payload: {'url': 'https://example.com'},
  );
  final res2 = IsolateSyncRpcBridge.callSync(
    port: port,
    token: token,
    op: 'batch_fetch',
    payload: [
      [{'url': 'https://a.test'}],
      null,
      'DemoRule',
      null,
    ],
  );
  replyPort.send((res1.handled, res1.data, res2.handled, res2.data));
}

void main() {
  tearDownAll(() async {
    await IsolateSyncRpcBridge.shutdown();
  });

  test('IsolateSyncRpcBridge handles synchronous cross-isolate RPC over 127.0.0.1 without disk polling', () async {
    const token = 'test-session-token-1';
    final port = await IsolateSyncRpcBridge.registerSession(token, (op, payload) async {
      if (op == 'http_fetch') {
        return 'ok:${(payload as Map)['url']}';
      }
      if (op == 'batch_fetch') {
        return ['item0', 'item1'];
      }
      return null;
    });
    expect(port, greaterThan(0));

    final receive = ReceivePort();
    await Isolate.spawn(_workerEchoEntry, (receive.sendPort, port, token));
    final result = await receive.first as (bool, Object?, bool, Object?);
    expect(result.$1, isTrue);
    expect(result.$2, 'ok:https://example.com');
    expect(result.$3, isTrue);
    expect(result.$4, ['item0', 'item1']);
    receive.close();

    IsolateSyncRpcBridge.unregisterSession(token);
    final closed = await Isolate.run(() {
      final res = IsolateSyncRpcBridge.callSync(
        port: port,
        token: token,
        op: 'http_fetch',
        payload: const {'url': 'https://example.com'},
      );
      return (res.handled, IsolateSyncRpcBridge.lastFailureReason);
    });
    expect(closed.$1, isFalse);
    expect(closed.$2, 'SESSION_CLOSED');
  });

  test('IsolateSyncRpcBridge.unregisterSession unblocks actively stalled callSync socket immediately', () async {
    const token = 'test-session-token-abort';
    final started = Completer<void>();
    final port = await IsolateSyncRpcBridge.registerSession(token, (op, payload) {
      if (!started.isCompleted) started.complete();
      return Completer<Object?>().future;
    });

    final receive = ReceivePort();
    await Isolate.spawn(_workerBlockedEntry, (receive.sendPort, port, token));
    await started.future.timeout(const Duration(seconds: 3));

    IsolateSyncRpcBridge.unregisterSession(token);
    final result = await receive.first.timeout(const Duration(seconds: 3)) as (bool, Object?, int);
    receive.close();

    expect(result.$1, isFalse);
    expect(result.$3, lessThan(2000));
  });
}
