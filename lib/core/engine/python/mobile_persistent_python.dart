import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'package:archive/archive_io.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:serious_python/serious_python.dart';

/// 当移动端当前打包形态未导出持久化 CPython 符号或缺少运行时包时抛出，用于安全回落。
class MobilePythonSymbolsUnavailableException implements Exception {
  final String message;
  const MobilePythonSymbolsUnavailableException(this.message);

  @override
  String toString() => message;
}

typedef MobilePythonRunOverride = Future<int> Function({
  required String workingDir,
  required String bootstrapPy,
});

/// 移动端持久化嵌入式 CPython 运行时（Android + iOS 共用 FFI/GIL 内核）
///
/// 规避 serious_python_android / serious_python_darwin 每次调用都执行
/// Py_Initialize / Py_Finalize（Android 上还重复覆盖已 dlopen 的 .so）导致的
/// C 扩展二次初始化崩溃与静态状态损坏：进程内仅初始化一次，永不 Py_Finalize。
class MobilePersistentPython {
  MobilePersistentPython._();

  static const MethodChannel _androidChannel = MethodChannel('android_plugin');
  static const MethodChannel _iosChannel = MethodChannel('deepcloud/ios_python_env');

  static bool _ready = false;
  static Future<void>? _initFuture;
  static List<String> _persistentSysPaths = const <String>[];

  @visibleForTesting
  static String? debugPlatformOverride;

  @visibleForTesting
  static MobilePythonRunOverride? debugRunOverride;

  @visibleForTesting
  static Future<void> Function(String scriptPath, String bootstrapPy)?
      debugFallbackOverride;

  @visibleForTesting
  static void resetForTest() {
    _ready = false;
    _initFuture = null;
    _persistentSysPaths = const <String>[];
    debugPlatformOverride = null;
    debugRunOverride = null;
    debugFallbackOverride = null;
  }

  static String get _effectivePlatform =>
      debugPlatformOverride ?? (kIsWeb ? 'web' : Platform.operatingSystem);

  /// 当前宿主是否为 iOS 平台
  static bool get isIosPlatform => _effectivePlatform == 'ios';

  /// 当前宿主是否为支持持久化嵌入式 CPython 的移动端平台（Android / iOS）
  static bool get isSupportedMobilePlatform {
    final plat = _effectivePlatform;
    return plat == 'android' || plat == 'ios';
  }

  /// 构造嵌入式 CPython 单次独立命名空间执行脚手架
  static String buildBootstrapPy(
    String scriptPath,
    String argPath,
    String workingDir,
  ) {
    final normalizedScript = scriptPath.replaceAll(r'\', '/');
    final normalizedArg = argPath.replaceAll(r'\', '/');
    final normalizedWorkDir = workingDir.replaceAll(r'\', '/');
    return 'import sys; sys.argv = ["$normalizedScript", "$normalizedArg"]; '
        '("$normalizedWorkDir" in sys.path) or sys.path.insert(0, "$normalizedWorkDir"); '
        '_ns = {"__name__": "__main__", "__file__": "$normalizedScript"}; '
        '_f = open("$normalizedScript", "r", encoding="utf-8"); '
        '_src = _f.read(); _f.close(); '
        'exec(compile(_src, "$normalizedScript", "exec"), _ns)';
  }

  static Future<void> _invokeFallback(
    String scriptPath,
    String bootstrapPy,
  ) async {
    final override = debugFallbackOverride;
    if (override != null) {
      await override(scriptPath, bootstrapPy);
      return;
    }
    await SeriousPython.runProgram(
      scriptPath,
      script: bootstrapPy,
      sync: true,
    );
  }

  /// 执行脚本，并在 iOS 持久化符号缺失时安全回落至 SeriousPython.runProgram
  static Future<int> runScriptWithFallback({
    required String scriptPath,
    required String workingDir,
    required String bootstrapPy,
  }) async {
    if (!isSupportedMobilePlatform) {
      await _invokeFallback(scriptPath, bootstrapPy);
      return 0;
    }
    try {
      return await runScript(workingDir: workingDir, bootstrapPy: bootstrapPy);
    } on MobilePythonSymbolsUnavailableException catch (e) {
      if (isIosPlatform) {
        debugPrint('[MobilePersistentPython] iOS 持久化符号不可用，回落至 SeriousPython: $e');
        await _invokeFallback(scriptPath, bootstrapPy);
        return 0;
      }
      rethrow;
    }
  }

  /// 组装跨平台 PYTHONPATH 列表
  @visibleForTesting
  static List<String> buildPythonPathEntries(
    String workingDir, {
    required List<String> extraPaths,
  }) {
    final seen = <String>{};
    final out = <String>[];
    for (final raw in <String>[workingDir, ...extraPaths]) {
      final trimmed = raw.trim();
      if (trimmed.isNotEmpty && seen.add(trimmed)) {
        out.add(trimmed);
      }
    }
    return out;
  }

  /// 确保移动端 CPython 运行时已完成一次性环境准备与单次初始化
  static Future<void> ensureInitialized(String workingDir) async {
    if (_ready) return;
    _initFuture ??= _initInternal(workingDir);
    try {
      await _initFuture;
    } catch (e) {
      _initFuture = null;
      rethrow;
    }
  }

  static Future<void> _initInternal(String workingDir) async {
    final plat = _effectivePlatform;
    final lib = plat == 'android'
        ? await _prepareAndroidEnv(workingDir)
        : plat == 'ios'
            ? await _prepareIosEnv(workingDir)
            : throw MobilePythonSymbolsUnavailableException('不支持的平台: $plat');

    final pyIsInitialized = lib
        .lookupFunction<Int Function(), int Function()>('Py_IsInitialized');
    if (pyIsInitialized() == 0) {
      final pyInitEx = lib
          .lookupFunction<Void Function(Int), void Function(int)>('Py_InitializeEx');
      final pyEvalSaveThread = lib
          .lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>(
        'PyEval_SaveThread',
      );
      pyInitEx(0);
      pyEvalSaveThread();
    }
    _ready = true;
  }

  static Future<DynamicLibrary> _prepareAndroidEnv(String workingDir) async {
    for (final nativeLib in const <String>['pyjni', 'xml2', 'xslt', 'exslt']) {
      try {
        await _androidChannel.invokeMethod<String>('loadLibrary', {'libname': nativeLib});
        if (nativeLib == 'pyjni') {
          await _setAndroidEnv('FLET_JNI_READY', '1');
        }
      } catch (e) {
        debugPrint('[MobilePersistentPython] loadLibrary($nativeLib) skipped: $e');
      }
    }

    final nativeDir = await _androidChannel.invokeMethod<String>('getNativeLibraryDir');
    if (nativeDir == null || nativeDir.isEmpty) {
      throw Exception('无法获取 Android nativeLibraryDir');
    }

    final bundleFile = File('$nativeDir/libpythonbundle.so');
    if (!await bundleFile.exists()) {
      throw Exception('Python bundle not found: ${bundleFile.path}');
    }

    final supportDir = await getApplicationSupportDirectory();
    final fletRoot = Directory(p.join(supportDir.path, 'flet'));
    final bundleDir = Directory(p.join(fletRoot.path, 'python_bundle'));
    final lib = _openPythonLibraryForPlatform('android');
    final pyIsInitialized = lib
        .lookupFunction<Int Function(), int Function()>('Py_IsInitialized');
    final alreadyAlive = pyIsInitialized() != 0;

    if (!alreadyAlive) {
      await _extractZipOnce(bundleFile, bundleDir);
    }

    final extraPaths = <String>[
      '${bundleDir.path}/modules',
      '${bundleDir.path}/stdlib',
    ];
    final siteFile = File('$nativeDir/libpythonsitepackages.so');
    if (await siteFile.exists()) {
      final siteDir = Directory(p.join(fletRoot.path, 'python_site_packages'));
      if (!alreadyAlive) {
        await _extractZipOnce(siteFile, siteDir);
      }
      if (await siteDir.exists()) {
        extraPaths.add(siteDir.path);
      }
    }

    final pathEntries = buildPythonPathEntries(workingDir, extraPaths: extraPaths);
    _persistentSysPaths = pathEntries.where((e) => e != workingDir).toList(growable: false);
    final pythonPath = pathEntries.join(':');
    await _setAndroidEnv('PYTHONDONTWRITEBYTECODE', '1');
    await _setAndroidEnv('PYTHONNOUSERSITE', '1');
    await _setAndroidEnv('PYTHONUNBUFFERED', '1');
    await _setAndroidEnv('LC_CTYPE', 'UTF-8');
    await _setAndroidEnv('PYTHONHOME', bundleDir.path);
    await _setAndroidEnv('PYTHONPATH', pythonPath);
    return lib;
  }

  static Future<DynamicLibrary> _prepareIosEnv(String workingDir) async {
    try {
      await SeriousPython.getPlatformVersion();
    } catch (_) {}

    String? bundlePath;
    try {
      bundlePath = await _iosChannel.invokeMethod<String>(
        'prepareEnv',
        {'workingDir': workingDir},
      );
    } on MissingPluginException {
      throw const MobilePythonSymbolsUnavailableException(
        'deepcloud/ios_python_env 通道未注册',
      );
    }

    if (bundlePath == null || bundlePath.isEmpty) {
      throw const MobilePythonSymbolsUnavailableException(
        'iOS python.bundle 资源包不可用',
      );
    }
    _persistentSysPaths = buildPythonPathEntries(
      workingDir,
      extraPaths: <String>[
        '$bundlePath/site-packages',
        '$bundlePath/stdlib',
        '$bundlePath/stdlib/lib-dynload',
      ],
    ).where((e) => e != workingDir).toList(growable: false);
    return _openPythonLibraryForPlatform('ios');
  }

  static Future<void> _setAndroidEnv(String name, String value) async {
    await _androidChannel.invokeMethod<String>('setEnvironmentVariable', {
      'name': name,
      'value': value,
    });
  }

  static DynamicLibrary _openPythonLibraryForPlatform(String plat) {
    if (plat == 'android') {
      return DynamicLibrary.open('libpython3.12.so');
    }
    if (plat == 'ios') {
      final candidates = <DynamicLibrary Function()>[
        DynamicLibrary.process,
        () => DynamicLibrary.open('serious_python_darwin.framework/serious_python_darwin'),
        () => DynamicLibrary.open('Python.framework/Python'),
        DynamicLibrary.executable,
      ];
      for (final loader in candidates) {
        try {
          final lib = loader();
          if (_hasRequiredSymbols(lib)) {
            return lib;
          }
        } catch (_) {}
      }
      throw const MobilePythonSymbolsUnavailableException(
        'iOS 构建未导出持久化 CPython C API 符号',
      );
    }
    throw MobilePythonSymbolsUnavailableException('不支持的平台: $plat');
  }

  static bool _hasRequiredSymbols(DynamicLibrary lib) {
    const required = <String>[
      'Py_IsInitialized',
      'Py_InitializeEx',
      'PyEval_SaveThread',
      'PyGILState_Ensure',
      'PyGILState_Release',
      'PyRun_SimpleString',
      'PyErr_Print',
      'PyErr_Clear',
    ];
    for (final sym in required) {
      if (!lib.providesSymbol(sym)) return false;
    }
    return true;
  }

  static Future<void> _extractZipOnce(File zipFile, Directory destDir) async {
    final stat = await zipFile.stat();
    final sig = '${stat.size}_${stat.modified.millisecondsSinceEpoch}';
    final marker = File(p.join(destDir.path, '.deepcloud_bundle_sig'));

    if (await destDir.exists() && await marker.exists()) {
      final existing = (await marker.readAsString()).trim();
      if (existing == sig) return;
    }

    if (await destDir.exists()) {
      await destDir.delete(recursive: true);
    }
    await destDir.create(recursive: true);

    final input = InputFileStream(zipFile.path);
    try {
      final archive = ZipDecoder().decodeBuffer(input);
      await extractArchiveToDiskAsync(archive, destDir.path, asyncWrite: true);
    } finally {
      await input.close();
    }
    await marker.writeAsString(sig, flush: true);
  }

  /// 在持久化 CPython 中于后台 Isolate 线程安全执行脚本（不阻塞 UI，不卸载解释器）
  static Future<int> runScript({
    required String workingDir,
    required String bootstrapPy,
  }) async {
    final override = debugRunOverride;
    if (override != null) {
      return override(workingDir: workingDir, bootstrapPy: bootstrapPy);
    }
    final plat = _effectivePlatform;
    await ensureInitialized(workingDir);
    final extraPrefix = _persistentSysPaths
        .map((dir) => dir.replaceAll(r'\', '/'))
        .map((dir) => '("$dir" in sys.path) or sys.path.append("$dir"); ')
        .join();
    final effectivePy =
        extraPrefix.isEmpty ? bootstrapPy : 'import sys; $extraPrefix$bootstrapPy';
    return Isolate.run(() {
      final proc = DynamicLibrary.process();
      final cMalloc = proc
          .lookupFunction<Pointer<Uint8> Function(IntPtr), Pointer<Uint8> Function(int)>('malloc');
      final cFree = proc
          .lookupFunction<Void Function(Pointer<Uint8>), void Function(Pointer<Uint8>)>('free');

      final lib = _openPythonLibraryForPlatform(plat);
      final gilEnsure = lib
          .lookupFunction<Int32 Function(), int Function()>('PyGILState_Ensure');
      final gilRelease = lib
          .lookupFunction<Void Function(Int32), void Function(int)>(
        'PyGILState_Release',
      );
      final runSimple = lib
          .lookupFunction<Int32 Function(Pointer<Uint8>), int Function(Pointer<Uint8>)>(
        'PyRun_SimpleString',
      );
      final errPrint = lib
          .lookupFunction<Void Function(), void Function()>('PyErr_Print');
      final errClear = lib
          .lookupFunction<Void Function(), void Function()>('PyErr_Clear');

      final bytes = utf8.encode(effectivePy);
      final scriptPtr = cMalloc(bytes.length + 1);
      final view = scriptPtr.asTypedList(bytes.length + 1);
      view.setRange(0, bytes.length, bytes);
      view[bytes.length] = 0;

      final state = gilEnsure();
      try {
        final rc = runSimple(scriptPtr);
        if (rc != 0) {
          errPrint();
          errClear();
        }
        return rc;
      } finally {
        gilRelease(state);
        cFree(scriptPtr);
      }
    });
  }
}
