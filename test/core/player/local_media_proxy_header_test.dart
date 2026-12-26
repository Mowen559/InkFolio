import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/local_media_proxy_redirect_helper.dart';

void main() {
  group('LocalMediaProxyRedirectHelper.isSafeForwardResponseHeader', () {
    test('丢弃含中文文件名的 content-disposition 与畸形控制字符', () {
      // 上游 UTF-8 文件名被 Dart 按 Latin-1 解码后的 mojibake（含 C1 控制字符 0x8E/0x9D 等）
      const mojibake = 'attachment;filename="æ¬¢è¿\u008Eæ\u009D¥é¾\u0099é¤\u0090é¦\u0086_ç¬¬1080é\u009B\u0086_h3sgyr_c51508_000.ts"';
      expect(LocalMediaProxyRedirectHelper.isSafeForwardResponseHeader('content-disposition', mojibake), isFalse);
      expect(LocalMediaProxyRedirectHelper.isSafeForwardResponseHeader('content-disposition', 'attachment;filename="movie.ts"'), isFalse);
      expect(LocalMediaProxyRedirectHelper.isSafeForwardResponseHeader('x-custom', '欢迎来龙餐馆'), isFalse);
      expect(LocalMediaProxyRedirectHelper.isSafeForwardResponseHeader('x-custom', 'abc\r\nevil: 1'), isFalse);
      expect(LocalMediaProxyRedirectHelper.isSafeForwardResponseHeader('x-custom', 'abc\u0085def'), isFalse);
    });

    test('保留播放必需的安全响应头', () {
      expect(LocalMediaProxyRedirectHelper.isSafeForwardResponseHeader('content-type', 'video/mp2t'), isTrue);
      expect(LocalMediaProxyRedirectHelper.isSafeForwardResponseHeader('content-length', '188000'), isTrue);
      expect(LocalMediaProxyRedirectHelper.isSafeForwardResponseHeader('content-range', 'bytes 0-1023/4096'), isTrue);
      expect(LocalMediaProxyRedirectHelper.isSafeForwardResponseHeader('accept-ranges', 'bytes'), isTrue);
      expect(LocalMediaProxyRedirectHelper.isSafeForwardResponseHeader('transfer-encoding', 'chunked'), isFalse);
      expect(LocalMediaProxyRedirectHelper.isSafeForwardResponseHeader('content-encoding', 'gzip'), isFalse);
      expect(LocalMediaProxyRedirectHelper.isSafeForwardResponseHeader('connection', 'keep-alive'), isFalse);
    });
  });
}
