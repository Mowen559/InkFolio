import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/player/image_enhancement_service.dart';
import 'package:deepcloud_mobile/core/player/player_picture_config_service.dart';
import 'package:deepcloud_mobile/core/player/player_shader_asset_service.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_image.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_picture_sheet.dart';

class _FakePlayerPlatform {
  final Map<String, String> properties = {};

  Future<void> setProperty(String key, String value) async {
    properties[key] = value;
  }
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('内置视频超分/去模糊与海报画质修复', () {
    late Directory tempDir;
    late Database testDb;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('player_enh_');
      testDb = await databaseFactoryFfi.openDatabase(
        p.join(tempDir.path, 'enh_test.db'),
        options: OpenDatabaseOptions(
          version: 9,
          singleInstance: false,
          onCreate: DatabaseSchemaMigrator.createDB,
          onOpen: DatabaseSchemaMigrator.onOpen,
        ),
      );
      AppDatabase.instance.setDatabaseForTesting(testDb);
    });

    tearDown(() async {
      await ImageEnhancementService.resetConfig();
      AppDatabase.instance.setDatabaseForTesting(null);
      await testDb.close();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('PictureEqConfig 兼容旧版 JSON 并正确保存新增强字段', () async {
      final legacy = PictureEqConfig.fromJson(const {'brightness': 12, 'contrast': -5});
      expect(legacy.brightness, 12);
      expect(legacy.superResMode, 'off');
      expect(legacy.casIntensity, 0);
      expect(legacy.deband, isFalse);
      expect(legacy.isDefault, isFalse);
      expect(const PictureEqConfig().isDefault, isTrue);

      await PlayerPictureConfigService.saveConfig(
        const PictureEqConfig(superResMode: 'anime_deblur', casIntensity: 65, deband: true),
      );
      final loaded = await PlayerPictureConfigService.loadConfig();
      expect(loaded.superResMode, 'anime_deblur');
      expect(loaded.casIntensity, 65);
      expect(loaded.deband, isTrue);
    });

    test('PlayerShaderAssetService 与 applyToPlayer 正确物化并注入 libmpv 属性', () async {
      final shaderDir = Directory(p.join(tempDir.path, 'shaders'));
      Future<String> fakeLoader(String assetPath) async {
        if (assetPath.endsWith('CAS.glsl')) {
          return '// cas\n#define SHARPENING 0.40\nvec4 hook() { return vec4(1.0); }';
        }
        return '// shader: $assetPath\nvec4 hook() { return vec4(1.0); }';
      }

      final fakePlayer = _FakePlayerPlatform();
      await PlayerPictureConfigService.applyToPlayer(
        fakePlayer,
        const PictureEqConfig(superResMode: 'anime_deblur', casIntensity: 65, deband: true),
        shaderDirOverride: shaderDir,
        assetLoaderOverride: fakeLoader,
        isWindowsOverride: false,
      );

      final glsl = fakePlayer.properties['glsl-shaders'] ?? '';
      expect(glsl, contains('Anime4K_Deblur_DoG.glsl'));
      expect(glsl, contains('CAS_active.glsl'));
      expect(glsl, contains(':'));
      expect(glsl.contains('\\'), isFalse);
      expect(fakePlayer.properties['scale'], 'ewa_lanczossharp');
      expect(fakePlayer.properties['cscale'], 'ewa_lanczossharp');
      expect(fakePlayer.properties['dscale'], 'mitchell');
      expect(fakePlayer.properties['deband'], 'yes');

      final casFile = File(p.join(shaderDir.path, 'CAS_active.glsl'));
      expect(casFile.readAsStringSync(), contains('#define SHARPENING 0.65'));

      // 恢复默认后清空着色器并还原轻量缩放器（保护老 TV/手机）
      await PlayerPictureConfigService.applyToPlayer(
        fakePlayer,
        const PictureEqConfig(),
        shaderDirOverride: shaderDir,
        assetLoaderOverride: fakeLoader,
        isWindowsOverride: false,
      );
      expect(fakePlayer.properties['glsl-shaders'], '');
      expect(fakePlayer.properties['scale'], 'bilinear');
      expect(fakePlayer.properties['deband'], 'no');
    });

    test('ImageEnhancementService 持久化与 HikerImage 降级安全渲染', () async {
      expect(ImageEnhancementService.notifier.value.enabled, isFalse);
      await ImageEnhancementService.saveConfig(
        const ImageEnhancementConfig(enabled: true, sharpness: 70),
      );
      expect(ImageEnhancementService.notifier.value.enabled, isTrue);
      expect(ImageEnhancementService.notifier.value.sharpness, 70);

      final reloaded = await ImageEnhancementService.loadConfig();
      expect(reloaded.enabled, isTrue);
      expect(reloaded.sharpness, 70);
    });

    testWidgets('PlayerPictureSheet 展示超分/去模糊/海报修复控件且 HikerImage 开启修复无异常', (tester) async {
      final fakePlayer = _FakePlayerPlatform();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  PlayerPictureSheet(player: fakePlayer),
                  const SizedBox(height: 12),
                  HikerImage(
                    imageUrl: 'data:image/png;base64,${base64Encode(const [
                          137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82,
                          0, 0, 0, 1, 0, 0, 0, 1, 8, 6, 0, 0, 0, 31, 21, 196, 137, 0,
                          0, 0, 13, 73, 68, 65, 84, 120, 156, 99, 248, 255, 255, 63, 0,
                          5, 254, 2, 254, 220, 204, 89, 231, 0, 0, 0, 0, 73, 69, 78,
                          68, 174, 66, 96, 130
                        ])}',
                    width: 60,
                    height: 80,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump();
        if (find.text('超分与模糊修复').evaluate().isNotEmpty) break;
      }

      expect(find.text('超分与模糊修复'), findsOneWidget);
      expect(find.text('动漫超分'), findsOneWidget);
      expect(find.text('去模糊超分'), findsOneWidget);
      expect(find.text('实景超分'), findsOneWidget);
      expect(find.text('自适应锐化 (CAS)'), findsOneWidget);
      expect(find.text('海报与封面清晰度修复'), findsOneWidget);

      await tester.ensureVisible(find.text('海报与封面清晰度修复'));
      await tester.tap(find.text('海报与封面清晰度修复'));
      await tester.pump();
      expect(ImageEnhancementService.notifier.value.enabled, isTrue);
    });
  });
}
