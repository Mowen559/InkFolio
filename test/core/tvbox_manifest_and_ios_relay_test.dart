import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/toolkits/lan_tvbox_relay_helper.dart';
import 'package:deepcloud_mobile/core/toolkits/neutral_lan_rpc_bridge.dart';
import 'package:deepcloud_mobile/core/toolkits/pc_jar_cache_helper.dart';
import 'package:deepcloud_mobile/core/toolkits/pc_jar_runtime_bridge.dart';
import 'package:deepcloud_mobile/core/toolkits/pc_tvbox_credential_sync.dart';
import 'package:deepcloud_mobile/core/toolkits/pc_unidbg_spider_runner.dart';
import 'package:deepcloud_mobile/core/toolkits/runtime_env_detector_service.dart';
import 'package:deepcloud_mobile/core/toolkits/runtime_env_platform_probes.dart';
import 'package:deepcloud_mobile/core/toolkits/tvbox_config_decryptor.dart';
import 'package:deepcloud_mobile/core/toolkits/tvbox_live_parser.dart';
import 'package:deepcloud_mobile/core/toolkits/tvbox_runtime_manifest_helper.dart';
import 'package:deepcloud_mobile/core/workbench/code_environment_config.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'dart:typed_data';

List<int> _buildZip(Map<String, String> files) {
  final archive = Archive();
  files.forEach((name, content) {
    final bytes = utf8.encode(content);
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  });
  return ZipEncoder().encode(archive)!;
}

void main() {
  group('TvboxRuntimeManifestHelper 契约与离线包校验', () {
    test('合法 manifest 与多镜像 URL 生成', () {
      final sha = sha256.convert(utf8.encode('demo')).toString();
      final manifest = {
        'schemaVersion': 1,
        'version': '2026.12.14',
        'mirrors': ['https://mirror.example.com/tvbox/'],
        'components': [
          {
            'id': 'tvbox-jvm-win-x64',
            'url': 'https://cdn.example.com/tvbox/jvm-win-x64.zip',
            'mirrorPath': 'jvm-win-x64.zip',
            'license': 'GPL-2.0-with-classpath-exception',
            'sha256': sha,
            'platforms': ['windows'],
          },
          {
            'id': 'py-pure-libs',
            'url': 'https://cdn.example.com/tvbox/py-pure-libs.zip',
            'license': 'MIT',
            'sha256': sha,
            'platforms': ['ios', 'android'],
            'textOnly': true,
          },
        ],
      };
      final res = TvboxRuntimeManifestHelper.validateManifest(manifest);
      expect(res.valid, isTrue);
      final urls = TvboxRuntimeManifestHelper.buildMirrorCandidateUrls(
        manifest,
        (manifest['components'] as List).first as Map<String, dynamic>,
      );
      expect(urls, [
        'https://cdn.example.com/tvbox/jvm-win-x64.zip',
        'https://mirror.example.com/tvbox/jvm-win-x64.zip',
      ]);
    });

    test('拒绝违禁壳标识、GPL-3.0 协议与未声明 textOnly 的 iOS 组件', () {
      final bad = {
        'schemaVersion': 1,
        'version': '1',
        'mirrors': const [],
        'components': [
          {
            'id': 'shell-real-core',
            'url': 'https://example.com/a.zip',
            'license': 'GPL-3.0',
            'sha256': 'bad-sha',
            'platforms': ['ios'],
          },
        ],
      };
      final res = TvboxRuntimeManifestHelper.validateManifest(bad);
      expect(res.valid, isFalse);
      expect(res.errors.length, greaterThanOrEqualTo(4));
    });

    test('离线 zip 导入校验 sha256、legal 目录及 iOS 二进制封禁', () async {
      final tmp = await Directory.systemTemp.createTemp('dc_tvbox_zip_');
      addTearDown(() => tmp.delete(recursive: true));

      final noLegalBytes = _buildZip({'bin/tool.txt': 'ok'});
      final noLegalZip = File('${tmp.path}/no_legal.zip')..writeAsBytesSync(noLegalBytes);
      final noLegalSha = sha256.convert(noLegalBytes).toString();

      final iosBlocked = await TvboxRuntimeManifestHelper.installFromOfflineZip(
        zipFile: noLegalZip,
        component: {'id': 'jvm', 'sha256': noLegalSha, 'requiresLegalDir': false},
        targetDir: Directory('${tmp.path}/out_ios'),
        isIosPlatform: true,
      );
      expect(iosBlocked['ok'], isFalse);

      final missingLegal = await TvboxRuntimeManifestHelper.installFromOfflineZip(
        zipFile: noLegalZip,
        component: {'id': 'jvm', 'sha256': noLegalSha, 'requiresLegalDir': true},
        targetDir: Directory('${tmp.path}/out_missing_legal'),
      );
      expect(missingLegal['ok'], isFalse);
      expect('${missingLegal['message']}', contains('legal'));

      final validBytes = _buildZip({
        'legal/NOTICE.txt': 'ClassPath Exception',
        'bin/java.exe': 'stub',
      });
      final validZip = File('${tmp.path}/valid.zip')..writeAsBytesSync(validBytes);
      final validSha = sha256.convert(validBytes).toString();

      final badHash = await TvboxRuntimeManifestHelper.installFromOfflineZip(
        zipFile: validZip,
        component: {'id': 'jvm', 'sha256': '0' * 64, 'requiresLegalDir': true},
        targetDir: Directory('${tmp.path}/out_bad_sha'),
      );
      expect(badHash['ok'], isFalse);

      final target = Directory('${tmp.path}/out_ok');
      final ok = await TvboxRuntimeManifestHelper.installFromOfflineZip(
        zipFile: validZip,
        component: {'id': 'jvm', 'sha256': validSha, 'requiresLegalDir': true},
        targetDir: target,
      );
      expect(ok['ok'], isTrue);
      expect(File('${target.path}/legal/NOTICE.txt').existsSync(), isTrue);

      final jarBytes = _buildZip({'META-INF/MANIFEST.MF': 'Manifest-Version: 1.0\n'});
      final jarFile = File('${tmp.path}/tvbox-jar-shims.jar')..writeAsBytesSync(jarBytes);
      final jarSha = sha256.convert(jarBytes).toString();
      final jarTarget = Directory('${tmp.path}/out_jar');
      final jarRes = await TvboxRuntimeManifestHelper.installFromOfflineZip(
        zipFile: jarFile,
        component: {
          'id': 'tvbox-jar-shims',
          'url': 'https://raw.githubusercontent.com/Mowen559/lib/main/tvbox/tvbox-jar-shims.jar',
          'sha256': jarSha,
        },
        targetDir: jarTarget,
      );
      expect(jarRes['ok'], isTrue);
      expect(File('${jarTarget.path}/tvbox-jar-shims.jar').existsSync(), isTrue);
    });
  });

  group('受管免 javac JRE 探针与 iOS lanRpc 转发重写', () {
    test('无 javac 但存在外置受管 JRE + tvbox-jar-shims 时标记为就绪', () async {
      final item = await RuntimeEnvDetectorService.probeJava(
        config: const CodeEnvironmentConfig(),
        platformOverride: 'windows',
        managedJavaBin: r'C:\dc\tvbox_runtime\tvbox-jvm\bin\java.exe',
        managedShimsJar: r'C:\dc\tvbox_runtime\tvbox-jar-shims\tvbox-jar-shims.jar',
        commandRunner: (bin, args, _) async {
          if (bin.contains('java.exe')) {
            return (exitCode: 0, stdout: '', stderr: 'openjdk version "21.0.5"');
          }
          return (exitCode: 1, stdout: '', stderr: 'not found');
        },
      );
      expect(item.available, isTrue);
      expect(item.version, '外置受管 JRE · 免 javac');
      expect(item.installedItems, contains('tvbox-jar-shims 预编译垫片'));
    });

    test('iOS 平台禁止二进制且需路由 lanRpc（纯文本库除外）', () async {
      final iosJava = await RuntimeEnvDetectorService.probeJava(
        config: const CodeEnvironmentConfig(),
        platformOverride: 'ios',
      );
      expect(iosJava.available, isFalse);
      expect(iosJava.canDownloadLocal, isFalse);
      expect(iosJava.extras['textOnlyAllowed'], isTrue);

      expect(LanTvboxRelayHelper.shouldRelayOnRestricted(kind: 'tvbox_jar', isIosOverride: true), isTrue);
      expect(LanTvboxRelayHelper.shouldRelayOnRestricted(kind: 'tvbox_cat', isIosOverride: true), isTrue);
      expect(LanTvboxRelayHelper.shouldRelayOnRestricted(kind: 'tvbox_py', isIosOverride: true), isTrue);
      expect(LanTvboxRelayHelper.shouldRelayOnRestricted(kind: 'js', isIosOverride: true), isFalse);

      final guide = LanTvboxRelayHelper.buildDesktopGuidance(
        stage: 'categories',
        itemId: 'x',
        title: 't',
        hasConfiguredPeer: false,
        isIos: true,
      ) as List;
      expect(guide.first['value'], '__lan_guide__');
    });

    test('跨设备 play 阶段回环与 proxy:// 地址安全重写为短效 /dsl/stream 且不泄露 Token', () {
      final raw = {
        'url': 'http://127.0.0.1:9978/proxy?do=live&id=1',
        'urls': [
          {'name': '线路1', 'url': 'proxy://do=m3u8&url=a'},
          {'name': '直连', 'url': 'https://cdn.example.com/1.m3u8'},
        ],
      };
      final rewritten = NeutralLanRpcBridge.rewritePlayPayloadForPeer(
        raw,
        'http://192.168.1.88:19898',
        localProxyPort: 9978,
      ) as Map<String, dynamic>;

      final url1 = rewritten['url'] as String;
      expect(url1, startsWith('http://192.168.1.88:19898/dsl/stream?st='));
      expect(url1.contains('127.0.0.1'), isFalse);
      expect(url1.contains('x-lan-token'), isFalse);

      final tok1 = Uri.parse(url1).queryParameters['st']!;
      expect(NeutralLanRpcBridge.resolveStreamTarget(tok1), 'http://127.0.0.1:9978/proxy?do=live&id=1');

      final urls = rewritten['urls'] as List;
      final proxyUrl = (urls[0] as Map)['url'] as String;
      final tok2 = Uri.parse(proxyUrl).queryParameters['st']!;
      expect(NeutralLanRpcBridge.resolveStreamTarget(tok2), 'http://127.0.0.1:9978/proxy?do=m3u8&url=a');
      expect((urls[1] as Map)['url'], 'https://cdn.example.com/1.m3u8');
    });
  });

  group('配置隐写/AES解密、相对协议重写与 P2 可选 unidbg 降级', () {
    test(r'支持图片尾 **Base64 隐写与 $#key#$ AES-128-CBC 十六进制配置解密', () {
      const sampleJson = '{"spider":"clan://localhost/spider.jar","sites":[{"key":"k1","name":"测试","type":3,"api":"csp_Test"}]}';
      final stegoBytes = <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, ...utf8.encode('**${base64.encode(utf8.encode(sampleJson))}')];
      final stegoOut = TvBoxConfigDecryptor.decryptToJsonText('', rawBytes: stegoBytes);
      expect(stegoOut, sampleJson);

      const keySeedStr = 'deepcloud1234567';
      final key = enc.Key(Uint8List.fromList(utf8.encode(keySeedStr)));
      final ivBytes = utf8.encode('1234567890abcdef');
      final iv = enc.IV(Uint8List.fromList(ivBytes));
      final encrypted = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc)).encrypt(sampleJson, iv: iv);
      String toHex(List<int> b) => b.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
      final hexPayload = '2423${toHex(utf8.encode(keySeedStr))}2324${toHex(encrypted.bytes)}${toHex(ivBytes)}';
      expect(TvBoxConfigDecryptor.decryptToJsonText(hexPayload), sampleJson);
    });

    test('支持 clan://、assets://、pkg:// 与 ./ 协议地址按 baseDir 与 sourceUrl 重写', () {
      expect(
        TvBoxLiveParser.resolveTvBoxResourcePath('clan://localhost/jar/sp.jar;md5;abcd', baseDir: '/tmp/tvbox'),
        contains('sp.jar;md5;abcd'),
      );
      expect(
        TvBoxLiveParser.resolveTvBoxResourcePath('assets://py/demo.py', sourceUrl: 'https://example.com/sub/tv.json'),
        'https://example.com/sub/py/demo.py',
      );
      expect(
        TvBoxLiveParser.resolveTvBoxResourcePath('pkg://lib/tool.js', sourceUrl: 'https://example.com/sub/tv.json'),
        'https://example.com/sub/lib/tool.js',
      );
    });

    test('可选 P2 unidbg 未安装时平滑降级且不阻塞 P0 主流程', () async {
      final res = await PcJarRuntimeBridge.runOptionalUnidbg(jarPath: 'nonexistent.jar');
      expect(res['ok'], isFalse);
      expect('${res['reason']}', isNotEmpty);
    });

    test('首镜像 HandshakeException 时自动降级 gh-proxy text/plain JSON 清单并完成安装', () async {
      final tmp = Directory.systemTemp.createTempSync('dc_tvbox_mirror_test_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final jarBytes = _buildZip({'META-INF/MANIFEST.MF': 'Manifest-Version: 1.0\n'});
      final jarSha = sha256.convert(jarBytes).toString();
      final depsBytes = _buildZip({'META-INF/MANIFEST.MF': 'Manifest-Version: 1.0\n'});
      final depsSha = sha256.convert(depsBytes).toString();

      final runtimeManifestJson = jsonEncode({
        'schemaVersion': 1,
        'version': '2026.12.14',
        'mirrors': ['https://gh-proxy.com/https://github.com/Mowen559/lib/releases/download/tvbox-runtime-v1'],
        'components': [
          {
            'id': 'tvbox-jar-shims',
            'url': 'https://github.com/Mowen559/lib/releases/download/tvbox-runtime-v1/tvbox-jar-shims.jar',
            'mirrorPath': 'tvbox-jar-shims.jar',
            'license': 'MIT',
            'sha256': jarSha,
            'platforms': ['windows'],
          },
        ],
      });
      final pcDepsManifestJson = jsonEncode({
        'pc': {
          'rawUrl': 'https://raw.githubusercontent.com/Mowen559/lib/main/tvbox/tvbox-runtime-deps-jvm.jar',
          'cdnUrl': 'https://cdn.jsdelivr.net/gh/Mowen559/lib@main/tvbox/tvbox-runtime-deps-jvm.jar',
          'sha256': depsSha,
        },
      });

      final dio = Dio();
      final seenUrls = <String>[];
      dio.httpClientAdapter = _MockHttpClientAdapter((options) async {
        final u = options.uri.toString();
        seenUrls.add(u);
        if (!u.startsWith('https://gh-proxy.com/') && u.contains('raw.githubusercontent.com')) {
          throw const HandshakeException('Connection terminated during handshake');
        }
        if (u.startsWith('https://github.com/')) {
          throw const HandshakeException('Connection terminated during handshake');
        }
        if (u.endsWith('tvbox-runtime-manifest.json')) {
          return ResponseBody.fromString(runtimeManifestJson, 200, headers: {
            Headers.contentTypeHeader: ['text/plain; charset=utf-8'],
          });
        }
        if (u.endsWith('manifest.json')) {
          return ResponseBody.fromString(pcDepsManifestJson, 200, headers: {
            Headers.contentTypeHeader: ['text/plain; charset=utf-8'],
          });
        }
        if (u.contains('tvbox-jar-shims.jar')) {
          return ResponseBody.fromBytes(jarBytes, 200);
        }
        if (u.contains('tvbox-runtime-deps-jvm.jar')) {
          return ResponseBody.fromBytes(depsBytes, 200);
        }
        return ResponseBody.fromString('not found', 404);
      });

      final progressPhases = <String>[];
      final res = await TvboxRuntimeManifestHelper.fetchAndInstallDefaultBundle(
        dio: dio,
        runtimeRoot: tmp,
        platform: 'windows',
        manifestUrl: 'https://raw.githubusercontent.com/Mowen559/lib/main/tvbox/tvbox-runtime-manifest.json',
        skipJvmIfReady: true,
        onProgress: (_, __, ___, phase) => progressPhases.add(phase),
      );
      expect(res['ok'], isTrue, reason: 'Result: $res');
      expect(seenUrls.any((u) => u.startsWith('https://gh-proxy.com/')), isTrue);
      expect(progressPhases, containsAll(['正在拉取运行时清单', '正在下载公共库', '正在下载 tvbox-jar-shims']));
      expect(File('${tmp.path}/tvbox-jar-shims/tvbox-jar-shims.jar').existsSync(), isTrue);
      expect(File('${tmp.path}/tvbox-runtime-deps-jvm.jar').existsSync(), isTrue);

      seenUrls.clear();
      final resCached = await TvboxRuntimeManifestHelper.fetchAndInstallDefaultBundle(
        dio: dio,
        runtimeRoot: tmp,
        platform: 'windows',
        manifestUrl: 'https://raw.githubusercontent.com/Mowen559/lib/main/tvbox/tvbox-runtime-manifest.json',
        skipJvmIfReady: true,
      );
      expect(resCached['ok'], isTrue);
      expect(seenUrls.any((u) => u.endsWith('.jar')), isFalse);
    });

    test('识别 Android .guard/.so 加固壳并驱动桌面诊断触发局域网协同回落', () async {
      final tmp = Directory.systemTemp.createTempSync('dc_guard_detect_test_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final guardJar = File('${tmp.path}/guard_spider.jar')
        ..writeAsBytesSync(_buildZip({
          'META-INF/MANIFEST.MF': 'Manifest-Version: 1.0\n',
          'assets/wexguard_v8.so': 'elf-stub',
          'assets/wexshinidie.guard': 'encrypted',
        }));
      final detected = await PcJarRuntimeBridge.detectAndroidNativeShellFile(guardJar);
      expect(detected, anyOf('wexguard_v8.so', 'wexshinidie.guard'));

      final diagList = [
        {'id': 'err_diag', 'title': '运行诊断：含原生加固壳', 'badge': '诊断'},
      ];
      expect(LanTvboxRelayHelper.isEmptyOrUnsupported(diagList), isTrue);
      expect(LanTvboxRelayHelper.extractLocalDiagnostic(diagList), '含原生加固壳');

      final guide = LanTvboxRelayHelper.buildDesktopGuidance(
        stage: 'list',
        itemId: 'x',
        title: 't',
        hasConfiguredPeer: false,
        localError: '该 Spider JAR 内含 Android 原生加密壳（wexguard_v8.so）',
      ) as List;
      expect(guide.first['title'], contains('wexguard_v8.so'));
    });

    test('PcUnidbgSpiderRunner 合并 assets/.guard 资源并完整探测 unidbg 运行时包', () async {
      final tmp = Directory.systemTemp.createTempSync('dc_unidbg_pack_test_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final rawJar = File('${tmp.path}/raw.jar')
        ..writeAsBytesSync(_buildZip({
          'classes.dex': 'dex-stub',
          'assets/demo_guard.so': 'elf-payload',
          'assets/demo.guard': 'guard-payload',
        }));
      final partJar = File('${tmp.path}/part.jar')
        ..writeAsBytesSync(_buildZip({
          'com/example/Spider.class': 'class-stub',
        }));
      await PcUnidbgSpiderRunner.mergeRawAssetsIntoJar(rawJar, partJar);
      final mergedNames = ZipDecoder().decodeBytes(partJar.readAsBytesSync()).files.map((e) => e.name).toSet();
      expect(mergedNames, containsAll(['com/example/Spider.class', 'assets/demo_guard.so', 'assets/demo.guard']));
      expect(mergedNames.contains('classes.dex'), isFalse);

      final packDir = Directory('${tmp.path}/tvbox_runtime/tvbox-unidbg-pack/deps')..createSync(recursive: true);
      File('${tmp.path}/tvbox_runtime/tvbox-unidbg-pack/android-stubs.jar').writeAsStringSync('stub');
      File('${tmp.path}/tvbox_runtime/tvbox-unidbg-pack/native-bridge.jar').writeAsStringSync('stub');
      File('${packDir.path}/unidbg-android-0.9.9.jar').writeAsStringSync('stub');
      final resolved = await PcUnidbgSpiderRunner.resolveUnidbgPaths(
        persistentRoot: tmp.path,
        findDex2Jar: () async => '',
        findDepsJar: () async => '',
      );
      expect(resolved, isNotNull);
      expect(resolved!.unidbgJars.length, 1);
      File('${packDir.path}/json-20240303.jar').writeAsStringSync('json');
      final liteDeps = <String>['base-deps.jar'];
      PcJarCacheHelper.appendOptionalJvmSupportJars(liteDeps, tmp.path);
      expect(liteDeps.length, 3);
      expect(liteDeps[1], endsWith('android-stubs.jar'));
      expect(liteDeps[2], endsWith('json-20240303.jar'));

      final item = RuntimeEnvPlatformProbes.buildDesktopJavaItem(
        plat: 'windows',
        javaBin: 'java.exe',
        javaRawVer: 'openjdk 21',
        javacRawVer: '',
        hasJava: true,
        hasJavac: false,
        hasManagedShims: true,
        hasDex2Jar: true,
        hasDepsJar: true,
        hasUnidbgPack: true,
      );
      expect(item.installedItems.any((s) => s.contains('tvbox-unidbg-pack')), isTrue);
      expect(item.missingItems, isEmpty);
    });

    test('PcTvboxCredentialSync 按作用域同步 seed.txt 与多目录文件并在退出后清理且不覆盖用户自建文件', () async {
      final tmp = Directory.systemTemp.createTempSync('dc_pc_cred_sync_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final cacheDir = Directory('${tmp.path}/cache')..createSync();
      final tempRoot = Directory('${tmp.path}/temp')..createSync();

      // 用户预先存在的自定义非托管文件不得被覆盖
      final manualFile = File('${tempRoot.path}/tvbox-win/TV/manual.txt')..createSync(recursive: true);
      manualFile.writeAsStringSync('user-custom-value');

      // Step 1: 首页无凭据（digest == ''，changed == false）
      final r0 = await PcTvboxCredentialSync.sync(
        cacheDir: cacheDir,
        credentials: const {},
        tempRootOverride: tempRoot,
      );
      expect(r0.digest, isEmpty);
      expect(r0.changed, isFalse);

      // Step 2: 播放切换传入 quark 凭据（changed == true）
      final r1 = await PcTvboxCredentialSync.sync(
        cacheDir: cacheDir,
        credentials: const {'quark': 'quark_demo_cookie=1'},
        tempRootOverride: tempRoot,
      );
      expect(r1.changed, isTrue);
      expect(r1.digest, isNotEmpty);

      final seedContent = File('${cacheDir.path}/unidbg_ctx/shared_prefs/seed.txt').readAsStringSync();
      expect(seedContent, contains('NewWexFnw_preferences\tWex_quark_cookie\tquark_demo_cookie=1'));
      expect(seedContent, contains('NewWexFnw_preferences\tpan.thread_proxy_mode\tjava'));
      expect(File('${cacheDir.path}/unidbg_ctx/files/TV/quark_cookie.txt').readAsStringSync(), 'quark_demo_cookie=1');
      expect(File('${tempRoot.path}/tvbox-win/TV/quark_cookie.txt').readAsStringSync(), 'quark_demo_cookie=1');
      expect(File('${tempRoot.path}/tvbox-ext/TVBox/quark_cookie.txt').readAsStringSync(), contains('quark_demo_cookie=1'));

      // Step 3: 相同凭据再次调用不触发重置（changed == false）
      final r2 = await PcTvboxCredentialSync.sync(
        cacheDir: cacheDir,
        credentials: const {'quark': 'quark_demo_cookie=1'},
        tempRootOverride: tempRoot,
      );
      expect(r2.changed, isFalse);

      // Step 4: 清空作用域凭据后自动清理托管项并保留非托管文件
      final r3 = await PcTvboxCredentialSync.sync(
        cacheDir: cacheDir,
        credentials: const {},
        tempRootOverride: tempRoot,
      );
      expect(r3.changed, isTrue);
      expect(File('${cacheDir.path}/unidbg_ctx/shared_prefs/seed.txt').readAsStringSync(), isNot(contains('Wex_quark_cookie')));
      expect(File('${cacheDir.path}/unidbg_ctx/files/TV/quark_cookie.txt').existsSync(), isFalse);
      expect(manualFile.readAsStringSync(), 'user-custom-value');
    });
  });
}

class _MockHttpClientAdapter implements HttpClientAdapter {
  _MockHttpClientAdapter(this._handler);
  final Future<ResponseBody> Function(RequestOptions options) _handler;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      _handler(options);

  @override
  void close({bool force = false}) {}
}
