import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'app_log_sink.dart';

/// 图片保存结果（保存到系统相册 / 下载目录）
class ImageSaveResult {
  final bool ok;
  final String path;
  final String? error;

  const ImageSaveResult({required this.ok, this.path = '', this.error});
}

/// 把图片字节写入系统相册（Android MediaStore: Pictures/InkFolio；桌面端落到下载目录/InkFolio）
class ImageGallerySaver {
  ImageGallerySaver._();

  static const MethodChannel _channel = MethodChannel('deepcloud/media_store');

  /// 按图片字节魔数推断扩展名（jpg / png / gif / webp / bmp / heic）
  static String detectExtension(Uint8List bytes) {
    bool startsWith(List<int> sig, [int offset = 0]) {
      if (bytes.length < offset + sig.length) return false;
      for (var i = 0; i < sig.length; i++) {
        if (bytes[offset + i] != sig[i]) return false;
      }
      return true;
    }

    if (startsWith(const [0xFF, 0xD8, 0xFF])) return 'jpg';
    if (startsWith(const [0x89, 0x50, 0x4E, 0x47])) return 'png';
    if (startsWith(const [0x47, 0x49, 0x46, 0x38])) return 'gif';
    if (startsWith(const [0x52, 0x49, 0x46, 0x46]) &&
        startsWith(const [0x57, 0x45, 0x42, 0x50], 8)) {
      return 'webp';
    }
    if (startsWith(const [0x42, 0x4D])) return 'bmp';
    if (startsWith(const [0x66, 0x74, 0x79, 0x70], 4)) return 'heic';
    return 'jpg';
  }

  static String mimeForExtension(String ext) {
    switch (ext.toLowerCase()) {
      case 'png':
        return 'image/png';
      case 'gif':
        return 'image/gif';
      case 'webp':
        return 'image/webp';
      case 'bmp':
        return 'image/bmp';
      case 'heic':
      case 'heif':
        return 'image/heic';
      default:
        return 'image/jpeg';
    }
  }

  static Future<ImageSaveResult> saveImageBytes(
    Uint8List bytes, {
    String? baseName,
  }) async {
    if (bytes.isEmpty) {
      return const ImageSaveResult(ok: false, error: '空图片');
    }
    final ext = detectExtension(bytes);
    final mime = mimeForExtension(ext);
    final stem = (baseName == null || baseName.trim().isEmpty)
        ? 'inkfolio'
        : baseName.trim();
    final name = '${stem}_${DateTime.now().millisecondsSinceEpoch}.$ext';

    if (Platform.isAndroid) {
      try {
        final res = await _channel.invokeMethod<dynamic>('saveImage', {
          'bytes': bytes,
          'name': name,
          'mimeType': mime,
        });
        if (res is Map) {
          final ok = res['ok'] == true;
          final path = res['path']?.toString() ?? '';
          final error = res['error']?.toString();
          await AppLogSink.write(
            '[ImageViewer]',
            'save ${ok ? 'ok' : 'fail'} path=$path${ok ? '' : ' err=$error'} bytes=${bytes.length}',
          );
          return ImageSaveResult(ok: ok, path: path, error: error);
        }
        await AppLogSink.write('[ImageViewer]',
            'save fail empty-result bytes=${bytes.length}');
        return const ImageSaveResult(ok: false, error: '保存失败');
      } on MissingPluginException {
        // 旧版本原生未注册该方法时退回文件保存
      } on PlatformException catch (e) {
        await AppLogSink.write(
            '[ImageViewer]', 'save fail ${e.code}: ${e.message}');
        return ImageSaveResult(ok: false, error: e.message ?? e.code);
      } catch (e) {
        await AppLogSink.write('[ImageViewer]', 'save fail $e');
        return ImageSaveResult(ok: false, error: '$e');
      }
    }

    try {
      Directory? dir;
      try {
        dir = await getDownloadsDirectory();
      } catch (_) {
        dir = null;
      }
      dir ??= await getApplicationDocumentsDirectory();
      final outDir = Directory('${dir.path}${Platform.pathSeparator}InkFolio');
      if (!outDir.existsSync()) outDir.createSync(recursive: true);
      final file = File('${outDir.path}${Platform.pathSeparator}$name');
      await file.writeAsBytes(bytes, flush: true);
      await AppLogSink.write('[ImageViewer]',
          'save ok path=${file.path} bytes=${bytes.length}');
      return ImageSaveResult(ok: true, path: file.path);
    } catch (e) {
      await AppLogSink.write('[ImageViewer]', 'save fail $e');
      return ImageSaveResult(ok: false, error: '$e');
    }
  }
}
