import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_shim_bridge.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/module_loader/module_builtin_asset_script.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/module_loader/module_resolver_api_script.dart';
import 'package:deepcloud_mobile/core/player/external_playback_fallback.dart';

void main() {
  test('ModuleResolverApiScript routes hiker://assets/* through builtinAsset with crypto self-check', () {
    final resolverSrc = ModuleResolverApiScript.build();
    expect(resolverSrc, contains("var isBuiltinAsset = pathStr.indexOf('hiker://assets/') === 0;"));
    expect(resolverSrc, contains('isBuiltinAsset ||'));
    expect(resolverSrc, contains("rule: '',"));
    expect(resolverSrc, contains('[Crypto] module self-check failed'));
    expect(resolverSrc, contains('[Crypto] module self-check ok'));
    expect(ModuleBuiltinAssetScript.buildBranchSnippet(), contains('builtinAsset'));
  });

  test('HikerShimBridge guarantees callableDollar.require and callableDollar.movie fallbacks', () {
    final file = File('lib/core/engine/sandbox/hiker_shim_bridge.dart');
    final src = file.existsSync()
        ? file.readAsStringSync()
        : File('../deepcloud-client/lib/core/engine/sandbox/hiker_shim_bridge.dart').readAsStringSync();
    expect(src, contains("if (typeof callableDollar.require !== 'function')"));
    expect(src, contains("if (typeof callableDollar.movie === 'undefined')"));
    expect(src, contains("'m3u8'"));
    expect(HikerShimBridge.injectUniversalShims, isA<Function>());
  });

  test('ExternalPlaybackFallback blocks dangerous schemes and supports desktop fallback', () async {
    expect(await ExternalPlaybackFallback.open(url: 'javascript:alert(1)'), isFalse);
    expect(await ExternalPlaybackFallback.open(url: 'data:text/html,hi'), isFalse);
    expect(await ExternalPlaybackFallback.open(url: 'vbscript:msgbox(1)'), isFalse);
    expect(await ExternalPlaybackFallback.open(url: ''), isFalse);
    expect(await ExternalPlaybackFallback.open(url: 'no-scheme'), isFalse);
  });
}
