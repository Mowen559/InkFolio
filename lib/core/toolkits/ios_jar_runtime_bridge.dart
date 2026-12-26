import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../config/app_directory_resolver.dart';
import 'pc_jar_cache_helper.dart';
import 'pc_tvbox_credential_sync.dart';

typedef _NativeRequestC = Pointer<Uint8> Function(Pointer<Uint8>, Pointer<Uint8>);
typedef _NativeRequestDart = Pointer<Uint8> Function(Pointer<Uint8>, Pointer<Uint8>);
typedef _NativeMallocC = Pointer<Uint8> Function(IntPtr);
typedef _NativeMallocDart = Pointer<Uint8> Function(int);
typedef _NativeFreeC = Void Function(Pointer<Uint8>);
typedef _NativeFreeDart = void Function(Pointer<Uint8>);

/// iOS 15.5+ 进程内无 JIT OpenJDK Mobile Zero 运行时桥接（Phase 1，纯 Java/DEX，无 Unicorn）。
/// 通过后台单工作 Isolate 串行调用 `TVAppleRuntimeRequest`，确保不阻塞 UI 主线程。
class IosJarRuntimeBridge {
  IosJarRuntimeBridge._();

  static bool? _symbolAvailableCache;
  static Isolate? _worker;
  static SendPort? _workerPort;
  static Completer<SendPort>? _workerStarting;

  @visibleForTesting
  static bool? debugAvailabilityOverride;

  @visibleForTesting
  static Future<String> Function(String resourcePath, String requestJson)? debugNativeRequestOverride;

  @visibleForTesting
  static void resetForTesting() {
    _symbolAvailableCache = null;
    debugAvailabilityOverride = null;
    debugNativeRequestOverride = null;
  }

  static bool get isSupported =>
      debugAvailabilityOverride ?? (!kIsWeb && Platform.isIOS && isAvailable());

  /// 无崩溃探测静态链接的 `TVAppleRuntimeRequest` 符号是否存在。
  static bool isAvailable() {
    if (debugAvailabilityOverride != null) return debugAvailabilityOverride!;
    if (kIsWeb || !Platform.isIOS) return false;
    final cached = _symbolAvailableCache;
    if (cached != null) return cached;
    try {
      DynamicLibrary.process().lookup<NativeFunction<_NativeRequestC>>('TVAppleRuntimeRequest');
      _symbolAvailableCache = true;
    } catch (_) {
      _symbolAvailableCache = false;
    }
    return _symbolAvailableCache!;
  }

  static String resolveResourcePath() {
    if (kIsWeb || !Platform.isIOS) return '';
    return p.dirname(Platform.resolvedExecutable);
  }

  static Future<Map<String, dynamic>> checkSupport() async {
    final supported = isSupported;
    if (!supported) {
      return {
        'supported': false,
        'platform': kIsWeb ? 'web' : Platform.operatingSystem,
        'runtime': 'ios-zero-jvm',
        'reason': '当前构建未集成 TVAppleRuntime.xcframework，请配对局域网协同节点。',
      };
    }
    return {
      'supported': true,
      'platform': 'ios',
      'runtime': 'ios-zero-jvm-phase1',
      'nativeSoSupported': false,
      'note': '已启用进程内无 JIT Zero JVM（支持纯 Java/DEX；含 .so 壳需局域网协同）。',
    };
  }

  static Future<void> trim() async {
    if (!isSupported) return;
    try {
      await _callNativeInBackground(resolveResourcePath(), jsonEncode(const {'command': 'trim'}));
    } catch (_) {}
  }

  static Future<dynamic> invoke(
    Dio dio, {
    required String jarPathOrUrl,
    List<String> depJars = const [],
    required String className,
    List<String> classCandidates = const [],
    required String method,
    String ext = '',
    List<dynamic> args = const [],
    Map<String, String> driveCredentials = const {},
    bool resetInstance = false,
    bool forceRetry = false,
    CancelToken? cancelToken,
  }) async {
    if (!isSupported) {
      return {'ok': false, 'supported': false, 'error': '当前 iOS 构建未启用嵌入式 Zero JVM'};
    }
    if (jarPathOrUrl.trim().isEmpty) {
      return {'ok': false, 'supported': false, 'error': '未配置 Spider Jar 地址'};
    }
    if (cancelToken?.isCancelled == true) {
      return const {'ok': false, 'cancelled': true, 'error': '请求已取消'};
    }
    final neg = PcJarCacheHelper.getNegativeCache('ios:$jarPathOrUrl', forceRetry: forceRetry);
    if (neg != null) return {'ok': false, 'error': neg, 'negCacheHit': true};

    final cacheDir = await _cacheRoot();
    final credSync = await PcTvboxCredentialSync.sync(cacheDir: cacheDir, credentials: driveCredentials);
    final File rawJar;
    try {
      rawJar = await _ensureJarCached(dio, jarPathOrUrl, cacheDir, cancelToken: cancelToken, forceRetry: forceRetry);
    } catch (e) {
      PcJarCacheHelper.putNegativeCache('ios:$jarPathOrUrl', '$e');
      return {'ok': false, 'error': '$e'};
    }
    if (cancelToken?.isCancelled == true) {
      return const {'ok': false, 'cancelled': true, 'error': '请求已取消'};
    }

    final meta = await PcJarCacheHelper.inspectJar(rawJar);
    if (meta.nativeHint != null) {
      return {
        'ok': false,
        'supported': false,
        'requiresAndroidNative': true,
        'errorCode': 'requires_android_native',
        'error': '该 Spider JAR 内含 Android 原生加密壳（${meta.nativeHint}），iOS Phase 1 暂不支持模拟 .so，请配对局域网节点协同执行',
      };
    }

    final resPath = resolveResourcePath();
    final jvmJar = await _ensureJvmJarInProcess(rawJar, cacheDir, meta, resPath, forceRetry: forceRetry);
    if (jvmJar == null) {
      return {
        'ok': false,
        'supported': false,
        'errorCode': 'dex2jar_unavailable',
        'error': '该 Spider 为 Android DEX 格式，当前预构建包未启用进程内 dex2jar，请配对局域网节点协同执行',
      };
    }

    final depPaths = <String>[];
    for (final dep in depJars) {
      try {
        final dRaw = await _ensureJarCached(dio, dep, cacheDir, cancelToken: cancelToken, forceRetry: forceRetry);
        final dMeta = await PcJarCacheHelper.inspectJar(dRaw);
        final dJvm = await _ensureJvmJarInProcess(dRaw, cacheDir, dMeta, resPath, forceRetry: forceRetry);
        if (dJvm != null) depPaths.add(dJvm.path);
      } catch (_) {}
    }

    final payload = jsonEncode({
      'command': 'invoke',
      'jarPath': jvmJar.path,
      'depJars': depPaths,
      'className': className,
      'classCandidates': classCandidates,
      'method': method,
      'ext': ext,
      'args': args,
      if (resetInstance || credSync.changed) 'resetInstance': true,
    });
    final rawResp = await _callNativeInBackground(resPath, payload);
    return _decodeResponse(rawResp);
  }

  static Map<String, dynamic> _decodeResponse(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final map = Map<String, dynamic>.from(decoded);
        if (map['ok'] == true) {
          return {'ok': true, 'data': map['data'], 'runtime': 'ios-zero-jvm'};
        }
        final code = '${map['errorCode'] ?? ''}'.trim();
        final err = '${map['error'] ?? 'iOS Zero JVM 执行失败'}';
        final needsNative = code == 'requires_android_native' ||
            err.contains('UnsatisfiedLinkError') ||
            err.contains('BaseSpiderGuard') ||
            err.contains('DexNative') ||
            err.contains('wexguard');
        return {
          'ok': false,
          if (needsNative) 'supported': false,
          if (needsNative) 'requiresAndroidNative': true,
          if (code.isNotEmpty) 'errorCode': code,
          'error': err,
        };
      }
    } catch (e) {
      return {'ok': false, 'error': 'iOS Zero JVM 响应解析失败: $e'};
    }
    return const {'ok': false, 'error': 'iOS Zero JVM 返回格式异常'};
  }

  static Future<File?> _ensureJvmJarInProcess(
    File rawJar,
    Directory cacheDir,
    JarInspectionMeta meta,
    String resourcePath, {
    bool forceRetry = false,
  }) async {
    if (meta.hasClass || !meta.hasDex) return rawJar;
    final outJar = File(p.join(cacheDir.path, 'jvm_v2_${meta.digest}.jar'));
    if (await outJar.exists() && await outJar.length() > 0) return outJar;
    final negKey = 'ios_d2j:${meta.digest}';
    if (PcJarCacheHelper.getNegativeCache(negKey, forceRetry: forceRetry) != null) return null;
    return PcJarCacheHelper.singleFlightConvert(outJar.path, () async {
      final partJar = File('${outJar.path}.part.jar');
      try {
        if (await partJar.exists()) await partJar.delete();
        final raw = await _callNativeInBackground(
          resourcePath,
          jsonEncode({'command': 'dex2jar', 'src': rawJar.path, 'dst': partJar.path}),
        );
        final decoded = _decodeResponse(raw);
        if (decoded['ok'] == true && await partJar.exists() && await partJar.length() > 0) {
          await partJar.rename(outJar.path);
          PcJarCacheHelper.clearNegativeCache(negKey);
          return outJar;
        }
        PcJarCacheHelper.putNegativeCache(negKey, '${decoded['error'] ?? 'dex2jar 失败'}');
        return null;
      } catch (e) {
        PcJarCacheHelper.putNegativeCache(negKey, '$e');
        return null;
      } finally {
        if (await partJar.exists()) await partJar.delete().catchError((_) => partJar);
      }
    });
  }

  static Future<File> _ensureJarCached(
    Dio dio,
    String rawJar,
    Directory cacheDir, {
    CancelToken? cancelToken,
    bool forceRetry = false,
  }) async {
    final parts = rawJar.split(RegExp(r';md5;', caseSensitive: false));
    final location = parts.first.trim();
    final expectedMd5 = parts.length > 1 ? parts[1].trim().toLowerCase() : '';
    if (!location.startsWith('http://') && !location.startsWith('https://')) {
      final local = File(location);
      if (!await local.exists()) throw StateError('未找到本地 Spider Jar 文件 ($location)');
      return local;
    }
    return PcJarCacheHelper.singleFlightDownload(location, () async {
      final jarsDir = Directory(p.join(cacheDir.path, 'jars'))..createSync(recursive: true);
      final hash = sha256.convert(utf8.encode(location)).toString();
      final file = File(p.join(jarsDir.path, '$hash.jar'));
      if (await file.exists() && await file.length() > 0 && !forceRetry) {
        if (expectedMd5.isEmpty || md5.convert(await file.readAsBytes()).toString() == expectedMd5) return file;
      }
      final resp = await dio.get<List<int>>(
        location,
        cancelToken: cancelToken,
        options: Options(responseType: ResponseType.bytes, headers: const {'User-Agent': 'okhttp/4.12.0'}),
      );
      final bytes = resp.data;
      if (bytes == null || bytes.isEmpty) throw StateError('无法下载 Jar: $location');
      if (expectedMd5.isNotEmpty && md5.convert(bytes).toString() != expectedMd5) throw StateError('Spider jar MD5 校验失败');
      await file.writeAsBytes(bytes, flush: true);
      return file;
    });
  }

  static Future<String> _callNativeInBackground(String resourcePath, String requestJson) async {
    final override = debugNativeRequestOverride;
    if (override != null) return override(resourcePath, requestJson);
    final port = await _ensureWorkerPort();
    final reply = ReceivePort();
    port.send([reply.sendPort, resourcePath, requestJson]);
    try {
      return '${await reply.first}';
    } finally {
      reply.close();
    }
  }

  static Future<SendPort> _ensureWorkerPort() async {
    if (_workerPort != null) return _workerPort!;
    if (_workerStarting != null) return _workerStarting!.future;
    final completer = Completer<SendPort>();
    _workerStarting = completer;
    final initPort = ReceivePort();
    _worker = await Isolate.spawn(_workerMain, initPort.sendPort, debugName: 'ios-zero-jvm-worker');
    initPort.listen((msg) {
      if (msg is SendPort) {
        _workerPort = msg;
        if (!completer.isCompleted) completer.complete(msg);
        initPort.close();
      }
    });
    return completer.future;
  }

  static void _workerMain(SendPort hostPort) {
    final commands = ReceivePort();
    hostPort.send(commands.sendPort);
    final procLib = DynamicLibrary.process();
    final reqFn = procLib.lookupFunction<_NativeRequestC, _NativeRequestDart>('TVAppleRuntimeRequest');
    final mallocFn = procLib.lookupFunction<_NativeMallocC, _NativeMallocDart>('malloc');
    final freeFn = procLib.lookupFunction<_NativeFreeC, _NativeFreeDart>('free');
    commands.listen((raw) {
      if (raw is! List || raw.length != 3) return;
      final replyPort = raw[0] as SendPort;
      final resPath = '${raw[1]}';
      final reqJson = '${raw[2]}';
      Pointer<Uint8> resPtr = nullptr;
      Pointer<Uint8> reqPtr = nullptr;
      Pointer<Uint8> outPtr = nullptr;
      try {
        resPtr = _allocUtf8(resPath, mallocFn);
        reqPtr = _allocUtf8(reqJson, mallocFn);
        outPtr = reqFn(resPtr, reqPtr);
        replyPort.send(outPtr == nullptr ? '{"ok":false,"errorCode":"null_response","error":"Native returned NULL"}' : _readUtf8(outPtr));
      } catch (e) {
        replyPort.send(jsonEncode({'ok': false, 'errorCode': 'ffi_error', 'error': '$e'}));
      } finally {
        if (resPtr != nullptr) freeFn(resPtr);
        if (reqPtr != nullptr) freeFn(reqPtr);
        if (outPtr != nullptr) freeFn(outPtr);
      }
    });
  }

  static Pointer<Uint8> _allocUtf8(String value, _NativeMallocDart malloc) {
    final bytes = utf8.encode(value);
    final ptr = malloc(bytes.length + 1);
    if (ptr == nullptr) throw StateError('malloc failed for UTF-8 buffer');
    final view = ptr.asTypedList(bytes.length + 1);
    view.setRange(0, bytes.length, bytes);
    view[bytes.length] = 0;
    return ptr;
  }

  static String _readUtf8(Pointer<Uint8> ptr) {
    final bytes = <int>[];
    for (var i = 0; ; i++) {
      final b = (ptr + i).value;
      if (b == 0) break;
      bytes.add(b);
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  static Future<Directory> _cacheRoot() async {
    try {
      final base = await AppDirectoryResolver.resolveSupportDirectory();
      return Directory(p.join(base.path, 'tvbox_ios_jar'))..createSync(recursive: true);
    } catch (_) {
      return Directory(p.join(Directory.systemTemp.path, 'deepcloud_tvbox_ios_jar'))..createSync(recursive: true);
    }
  }

  static Future<void> dispose() async {
    await trim();
    _worker?.kill(priority: Isolate.immediate);
    _worker = null;
    _workerPort = null;
    _workerStarting = null;
  }
}
