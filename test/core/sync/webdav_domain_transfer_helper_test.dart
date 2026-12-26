import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/sync/webdav_domain_transfer_helper.dart';

void main() {
  test('decodes both gzipped and legacy plaintext JSON transparently', () {
    final original = {'schemaVersion': 2, 'items': [{'id': '1', 'title': 'Demo 中文'}]};
    final gzBytes = WebDavDomainTransferHelper.encodeGzipJson(original);
    final plainBytes = utf8.encode(jsonEncode(original));
    expect(gzBytes[0], 0x1f);
    expect(gzBytes[1], 0x8b);
    expect(WebDavDomainTransferHelper.decodeJsonBytes(gzBytes), original);
    expect(WebDavDomainTransferHelper.decodeJsonBytes(plainBytes), original);
  });

  test('picks conservative concurrency for Jianguoyun and isolates failing tasks', () async {
    expect(WebDavDomainTransferHelper.recommendedConcurrency('https://dav.jianguoyun.com/dav/'), 2);
    expect(WebDavDomainTransferHelper.recommendedConcurrency('https://alist.example.com/dav/'), 4);

    final out = await WebDavDomainTransferHelper.runBounded<int>(
      [1, 2, 3, 4, 5],
      concurrency: 2,
      task: (n) async {
        if (n == 3) throw StateError('boom');
      },
    );
    expect(out.succeeded, 4);
    expect(out.errors.length, 1);
  });

  test('caps snapshot history list to latest 5 entries', () {
    var list = <String>[];
    for (var i = 1; i <= 7; i++) {
      list = WebDavDomainTransferHelper.appendSnapshotEntry(list, 'snapshots/m-$i.json');
    }
    expect(list.length, 5);
    expect(list.first, 'snapshots/m-7.json');
    expect(list.last, 'snapshots/m-3.json');
  });
}
