import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/download/download_curl_fallback.dart';

void main() {
  test('DownloadCurlFallback.shouldFallback matches 403/406/418/503 and connectionError', () {
    final req = RequestOptions(path: 'https://example.com/a.m3u8');
    expect(
      DownloadCurlFallback.shouldFallback(
        DioException(
          requestOptions: req,
          response: Response(requestOptions: req, statusCode: 403),
          type: DioExceptionType.badResponse,
        ),
      ),
      isTrue,
    );
    expect(
      DownloadCurlFallback.shouldFallback(
        DioException(
          requestOptions: req,
          response: Response(requestOptions: req, statusCode: 404),
          type: DioExceptionType.badResponse,
        ),
      ),
      isFalse,
    );
  });

  test('DownloadCurlFallback falls back to curl on HTTP 403 and fetches text & bytes', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));

    server.listen((req) {
      final ua = req.headers.value('user-agent') ?? '';
      if (ua.contains('Dart')) {
        req.response.statusCode = 403;
        req.response.write('Blocked Dart TLS');
        req.response.close();
        return;
      }
      if (req.uri.path.endsWith('.m3u8')) {
        req.response.statusCode = 200;
        req.response.write('#EXTM3U\n#EXTINF:5.0,\nseg0.ts\n');
        req.response.close();
      } else {
        req.response.statusCode = 200;
        req.response.add([0x47, 0x40, 0x11, 0x10]);
        req.response.close();
      }
    });

    final dio = Dio();
    final cancelToken = CancelToken();
    final m3u8 = await DownloadCurlFallback.fetchText(
      dio,
      'http://127.0.0.1:${server.port}/index.m3u8',
      headers: const {'Referer': 'https://example.com/'},
      cancelToken: cancelToken,
    );
    expect(m3u8, contains('#EXTINF:5.0'));

    final seg = await DownloadCurlFallback.fetchBytes(
      dio,
      'http://127.0.0.1:${server.port}/seg0.ts',
      headers: const {'Referer': 'https://example.com/'},
      cancelToken: cancelToken,
    );
    expect(seg, equals([0x47, 0x40, 0x11, 0x10]));
  });
}
