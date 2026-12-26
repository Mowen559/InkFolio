import 'package:deepcloud_mobile/core/config/appearance_config_service.dart';
import 'package:deepcloud_mobile/core/sync/sync_storage_filter.dart';
import 'package:deepcloud_mobile/core/theme/local_skin_library_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final service = AppearanceConfigService.instance;
  final library = LocalSkinLibraryService.instance;
  final memStore = <String, String>{};

  setUp(() async {
    memStore.clear();
    service.debugVarReaderOverride = (key) async => memStore[key];
    service.debugVarWriterOverride = (key, value) async => memStore[key] = value;
    library.debugVarReaderOverride = (key) async => memStore[key];
    library.debugVarWriterOverride = (key, value) async => memStore[key] = value;
    await library.clear();
    await service.resetDefaults();
  });

  tearDown(() async {
    await library.clear();
    await service.resetDefaults();
    service.debugVarReaderOverride = null;
    service.debugVarWriterOverride = null;
    library.debugVarReaderOverride = null;
    library.debugVarWriterOverride = null;
  });

  test('persists 4+3 dimensions and triggers pureTextGuard under low opacity', () async {
    await service.setSkinId('cyberpunk');
    expect(service.skinId, 'cyberpunk');
    expect(service.accentColorValue, 0xFFF43F5E);

    await service.setSurfaceOpacity(0.32);
    expect(service.surfaceMode, 'transparent');
    expect(service.liquidGlassEnabled, isTrue);
    expect(service.pureTextGuard, isTrue);

    await service.setDensity('compact');
    await service.setControlStyle('glow');
    await service.setWallpaperDim(0.55);

    final snapshot = Map<String, String>.from(memStore);
    await service.resetDefaults();
    memStore.addAll(snapshot);
    await service.init(force: true);

    expect(service.skinId, 'cyberpunk');
    expect(service.surfaceMode, 'transparent');
    expect(service.surfaceOpacity, closeTo(0.32, 0.001));
    expect(service.pureTextGuard, isTrue);
    expect(service.density, 'compact');
    expect(service.controlStyle, 'glow');
    expect(service.wallpaperDim, closeTo(0.55, 0.001));
  });

  test('imports and exports .dcskin 2.0 json locally cleanly', () async {
    const sample = '''
    {
      "schemaVersion": "2.0.0",
      "name": "冰川测试",
      "appearance": "dark",
      "skin": "nordic",
      "primary": "#0284C7",
      "radius": 1.0,
      "surface": "glass",
      "surfaceOpacity": 0.65,
      "density": "comfortable",
      "buttonVariant": "glow",
      "wallpaperDim": 0.42
    }
    ''';

    final pkg = await service.applyDcSkinJson(sample);
    expect(pkg, isNotNull);
    expect(service.themeModePref, AppThemeModePref.dark);
    expect(service.skinId, 'nordic');
    expect(service.surfaceMode, 'glass');
    expect(service.controlStyle, 'glow');

    final exported = service.exportDcSkinJson(name: '导出校验');
    expect(exported.contains('"schemaVersion": "2.0.0"'), isTrue);
    expect(exported.contains('"skin": "nordic"'), isTrue);

    final bad = await service.applyDcSkinJson('not-json');
    expect(bad, isNull);
  });

  test('appearance config key is strictly local-only and never cloud-synced', () {
    expect(SyncStorageFilter.isLocalOnlyStorageKey(AppearanceConfigService.storageKey), isTrue);
    expect(SyncStorageFilter.domainManagedStorageKeys.contains(AppearanceConfigService.storageKey), isFalse);
  });
}
