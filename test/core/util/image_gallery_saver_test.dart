import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/util/image_gallery_saver.dart';

void main() {
  test('detectExtension 按魔数识别图片格式', () {
    expect(ImageGallerySaver.detectExtension(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0])), 'jpg');
    expect(ImageGallerySaver.detectExtension(Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D])), 'png');
    expect(ImageGallerySaver.detectExtension(Uint8List.fromList([0x47, 0x49, 0x46, 0x38, 0x39])), 'gif');
    expect(
      ImageGallerySaver.detectExtension(
          Uint8List.fromList([0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x45, 0x42, 0x50])),
      'webp',
    );
    expect(ImageGallerySaver.detectExtension(Uint8List.fromList([0x42, 0x4D, 0x00])), 'bmp');
    expect(ImageGallerySaver.detectExtension(Uint8List.fromList([0, 0, 0, 0, 0x66, 0x74, 0x79, 0x70])), 'heic');
    expect(ImageGallerySaver.detectExtension(Uint8List.fromList([1, 2, 3])), 'jpg');
  });

  test('mimeForExtension 映射', () {
    expect(ImageGallerySaver.mimeForExtension('png'), 'image/png');
    expect(ImageGallerySaver.mimeForExtension('WEBP'), 'image/webp');
    expect(ImageGallerySaver.mimeForExtension('jpg'), 'image/jpeg');
    expect(ImageGallerySaver.mimeForExtension('heic'), 'image/heic');
  });
}
