import 'dart:io';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import '../config/app_directory_resolver.dart';

typedef ShaderAssetLoader = Future<String> Function(String assetPath);

/// 内置标准 libmpv GLSL 着色器物化服务（零外部下载，跨平台正斜杠路径输出）
class PlayerShaderAssetService {
  PlayerShaderAssetService._();

  static const String assetPrefix = 'assets/shaders/';
  static const Map<String, String> modeToFile = {
    'anime_restore': 'Anime4K_Restore_CNN_S.glsl',
    'anime_deblur': 'Anime4K_Deblur_DoG.glsl',
    'fsrcnnx': 'FSRCNNX_x2_8-0-4-1.glsl',
  };

  static Future<Directory> _resolveShaderDir(Directory? dirOverride) async {
    if (dirOverride != null) {
      if (!dirOverride.existsSync()) dirOverride.createSync(recursive: true);
      return dirOverride;
    }
    final support = await AppDirectoryResolver.resolveSupportDirectory();
    final dir = Directory(p.join(support.path, 'shaders'));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }

  static Future<String> _materializeFile(
    String fileName, {
    Directory? dirOverride,
    ShaderAssetLoader? assetLoader,
    String Function(String raw)? transform,
    String? outFileName,
  }) async {
    final dir = await _resolveShaderDir(dirOverride);
    final loader = assetLoader ?? rootBundle.loadString;
    var content = await loader('$assetPrefix$fileName');
    if (transform != null) content = transform(content);
    final target = File(p.join(dir.path, outFileName ?? fileName));
    if (!target.existsSync() || target.readAsStringSync() != content) {
      target.writeAsStringSync(content);
    }
    return target.path.replaceAll('\\', '/');
  }

  /// 根据增强配置物化并返回应下发至 `libmpv` `glsl-shaders` 的本地文件路径列表
  static Future<List<String>> materializeForConfig({
    required String superResMode,
    required int casIntensity,
    Directory? dirOverride,
    ShaderAssetLoader? assetLoader,
  }) async {
    final paths = <String>[];
    final superResFile = modeToFile[superResMode];
    if (superResFile != null) {
      try {
        paths.add(await _materializeFile(
          superResFile,
          dirOverride: dirOverride,
          assetLoader: assetLoader,
        ));
      } catch (_) {}
    }

    final clampedCas = casIntensity.clamp(0, 100);
    if (clampedCas > 0) {
      final ratio = (clampedCas / 100.0).toStringAsFixed(2);
      try {
        paths.add(await _materializeFile(
          'CAS.glsl',
          dirOverride: dirOverride,
          assetLoader: assetLoader,
          outFileName: 'CAS_active.glsl',
          transform: (raw) => raw.replaceFirst(
            RegExp(r'#define\s+SHARPENING\s+[0-9.]+'),
            '#define SHARPENING $ratio',
          ),
        ));
      } catch (_) {}
    }
    return paths;
  }
}
