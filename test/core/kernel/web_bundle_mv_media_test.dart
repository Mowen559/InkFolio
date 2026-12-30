import 'dart:io';
import 'package:deepcloud_mobile/core/kernel/web_bundle_static_server.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  tearDown(() async {
    await WebBundleStaticServer.instance.stopForTest();
  });

  test('CSP allows MV media-src while keeping connect-src strict', () {
    expect(
      WebBundleStaticServer.cspHeader,
      contains("media-src 'self' data: blob: https: http:"),
    );
    expect(WebBundleStaticServer.cspHeader, contains("connect-src 'self'"));
    expect(WebBundleStaticServer.cspHeader, isNot(contains('connect-src *')));
  });

  test('parseByteRange handles standard, open-ended, suffix, and invalid ranges', () {
    expect(
      WebBundleStaticServer.parseByteRange('bytes=0-9', 100),
      (satisfiable: true, start: 0, end: 9),
    );
    expect(
      WebBundleStaticServer.parseByteRange('bytes=50-', 100),
      (satisfiable: true, start: 50, end: 99),
    );
    expect(
      WebBundleStaticServer.parseByteRange('bytes=-12', 100),
      (satisfiable: true, start: 88, end: 99),
    );
    expect(
      WebBundleStaticServer.parseByteRange('bytes=90-999', 100),
      (satisfiable: true, start: 90, end: 99),
    );
    expect(
      WebBundleStaticServer.parseByteRange('bytes=100-120', 100),
      (satisfiable: false, start: -1, end: -1),
    );
    expect(WebBundleStaticServer.parseByteRange('bytes=0-1,2-3', 100), isNull);
    expect(WebBundleStaticServer.parseByteRange(null, 100), isNull);
  });

  test('Serves MP4 with video/mp4 MIME, 206 partial content, and 416 on out-of-range', () async {
    final tempRoot = await Directory.systemTemp.createTemp('mohai_mv_srv_');
    addTearDown(() async {
      if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
    });
    final payload = List<int>.generate(64, (i) => i);
    final mp4 = File(p.join(tempRoot.path, 'loop.mp4'));
    await mp4.writeAsBytes(payload);

    final url = await WebBundleStaticServer.instance.mountBundle(
      rootDir: tempRoot,
      entryHtml: 'loop.mp4',
    );
    final client = HttpClient();
    try {
      final req206 = await client.getUrl(Uri.parse(url));
      req206.headers.set(HttpHeaders.rangeHeader, 'bytes=10-25');
      final resp206 = await req206.close();
      expect(resp206.statusCode, HttpStatus.partialContent);
      expect(resp206.headers.contentType?.mimeType, 'video/mp4');
      expect(resp206.headers.value('accept-ranges'), 'bytes');
      expect(resp206.headers.value('content-range'), 'bytes 10-25/64');
      final body = await resp206.fold<List<int>>([], (acc, chunk) => acc..addAll(chunk));
      expect(body, payload.sublist(10, 26));

      final req416 = await client.getUrl(Uri.parse(url));
      req416.headers.set(HttpHeaders.rangeHeader, 'bytes=80-90');
      final resp416 = await req416.close();
      expect(resp416.statusCode, HttpStatus.requestedRangeNotSatisfiable);
      expect(resp416.headers.value('content-range'), 'bytes */64');
      await resp416.drain<void>();
    } finally {
      client.close(force: true);
    }
  });
}
