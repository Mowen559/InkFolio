import 'dart:io';
import 'package:path/path.dart' as p;

/// 移动端嵌入式 Python（Android / iOS）三方 site-packages 自动准备脚本
///
/// 从 `requirements-mobile.txt` 读取通用基础依赖，调用 `serious_python:main package`
/// 下载对应架构的移动端预编译 wheel 与纯 Python 包，输出到目标 `SERIOUS_PYTHON_SITE_PACKAGES` 目录。
Future<void> main(List<String> args) async {
  String platform = 'Android';
  String? outputDir;
  List<String> archs = <String>[];

  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--platform' && i + 1 < args.length) {
      platform = args[++i];
    } else if (arg == '--output' && i + 1 < args.length) {
      outputDir = args[++i];
    } else if (arg == '--arch' && i + 1 < args.length) {
      archs.add(args[++i]);
    }
  }

  if (platform != 'Android' && platform != 'iOS') {
    stderr.writeln('不支持的平台: $platform（仅支持 Android / iOS）');
    exit(2);
  }

  final reqFile = File('requirements-mobile.txt');
  if (!await reqFile.exists()) {
    stderr.writeln('未找到依赖清单: ${reqFile.path}');
    exit(2);
  }

  final reqs = loadRequirementsFromFile(reqFile);
  if (reqs.isEmpty) {
    stderr.writeln('requirements-mobile.txt 未包含任何依赖项');
    exit(2);
  }

  final resolvedOutput = pathResolveOutput(outputDir);
  if (archs.isEmpty) {
    archs = platform == 'Android'
        ? <String>['arm64-v8a', 'armeabi-v7a', 'x86_64']
        : <String>['iphoneos.arm64', 'iphonesimulator.arm64', 'iphonesimulator.x86_64'];
  }

  final tempRoot = await Directory.systemTemp.createTemp('dc_sp_pkg_');
  final srcDir = Directory(p.join(tempRoot.path, 'src'));
  final assetZip = File(p.join(tempRoot.path, 'app.zip'));
  try {
    await srcDir.create(recursive: true);
    await File(p.join(srcDir.path, 'main.py')).writeAsString('# DeepCloud Python runtime\n');
    await Directory(resolvedOutput).create(recursive: true);

    final cmdArgs = <String>[
      'run',
      'serious_python:main',
      'package',
      srcDir.path,
      '-p',
      platform,
      '--cleanup',
      '-a',
      assetZip.path,
      for (final arch in archs) ...<String>['--arch', arch],
      for (final req in reqs) ...<String>['-r', req],
    ];

    stdout.writeln('正在为 $platform (${archs.join(', ')}) 安装 ${reqs.length} 个 Python 基础依赖 -> $resolvedOutput');
    final proc = await Process.start(
      Platform.isWindows ? 'dart.bat' : 'dart',
      cmdArgs,
      environment: <String, String>{
        ...Platform.environment,
        'SERIOUS_PYTHON_SITE_PACKAGES': resolvedOutput,
      },
      mode: ProcessStartMode.inheritStdio,
    );
    final code = await proc.exitCode;
    if (code != 0) {
      stderr.writeln('serious_python 依赖打包失败，退出码: $code');
      exit(code);
    }
    stdout.writeln('✅ $platform Python site-packages 已就绪: $resolvedOutput');
  } finally {
    try {
      await tempRoot.delete(recursive: true);
    } catch (_) {}
  }
}

/// 解析依赖文件（忽略空行与 `#` 注释）
List<String> loadRequirementsFromFile(File file) {
  return file
      .readAsLinesSync()
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty && !line.startsWith('#'))
      .toList(growable: false);
}

/// 解析 `SERIOUS_PYTHON_SITE_PACKAGES` 目标路径
String pathResolveOutput(String? explicitOutput) {
  final raw = (explicitOutput != null && explicitOutput.trim().isNotEmpty)
      ? explicitOutput.trim()
      : (Platform.environment['SERIOUS_PYTHON_SITE_PACKAGES']?.trim().isNotEmpty == true
          ? Platform.environment['SERIOUS_PYTHON_SITE_PACKAGES']!.trim()
          : '.ci-python-site-packages');
  return p.normalize(Directory(raw).absolute.path);
}
