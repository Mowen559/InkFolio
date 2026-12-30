import 'dart:convert';
import 'dart:io';
import 'package:deepcloud_mobile/core/config/danmaku_preferences.dart';
import 'package:deepcloud_mobile/core/kernel/bridge_namespace_registry.dart';
import 'package:deepcloud_mobile/core/kernel/font_asset_registry.dart';
import 'package:deepcloud_mobile/core/kernel/slot_registry.dart';
import 'package:deepcloud_mobile/core/kernel/subtitle_transform_bridge.dart';
import 'package:deepcloud_mobile/core/kernel/web_bundle_manifest.dart';
import 'package:deepcloud_mobile/core/player/danmaku_service.dart';
import 'package:deepcloud_mobile/presentation/components/danmaku_renderer_helper.dart';
import 'package:deepcloud_mobile/presentation/components/danmaku_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    DanmakuPreferences.instance.resetForTesting();
    SubtitleTransformBridge.instance.resetForTest();
    BridgeNamespaceRegistry.instance.ensureBuiltinsRegistered();
  });

  group('DanmakuPreferences & DanmakuView filtering', () {
    test('defaults, strokeWidthScale clamp and isModeVisible mapping', () {
      final prefs = DanmakuPreferences.instance;
      expect(prefs.showScroll, isTrue);
      expect(prefs.showTop, isTrue);
      expect(prefs.showBottom, isTrue);
      expect(prefs.showReverse, isTrue);
      expect(prefs.strokeWidthScale, 1.0);
      expect(prefs.textGradient, isFalse);
      expect(prefs.fontFamily, isEmpty);

      expect(DanmakuPreferences.clampStrokeScale(-1.0), 0.0);
      expect(DanmakuPreferences.clampStrokeScale(3.5), 2.0);
      expect(DanmakuPreferences.clampStrokeScale(double.nan), 1.0);

      prefs.resetForTesting(
        showScroll: false,
        showTop: true,
        showBottom: false,
        showReverse: true,
        strokeWidthScale: 1.5,
        textGradient: true,
        fontFamily: 'CustomSans',
      );
      expect(prefs.isModeVisible(1), isFalse);
      expect(prefs.isModeVisible(2), isFalse);
      expect(prefs.isModeVisible(3), isFalse);
      expect(prefs.isModeVisible(4), isFalse);
      expect(prefs.isModeVisible(5), isTrue);
      expect(prefs.isModeVisible(6), isTrue);
      expect(prefs.strokeWidthScale, 1.5);
      expect(prefs.textGradient, isTrue);
      expect(prefs.fontFamily, 'CustomSans');
    });

    test('DanmakuView.selectActiveIndices filters disabled modes', () {
      final items = <DanmakuItem>[
        const DanmakuItem(time: 1.0, text: 'scroll', color: Colors.white, mode: 1),
        const DanmakuItem(time: 1.2, text: 'bottom', color: Colors.white, mode: 4),
        const DanmakuItem(time: 1.4, text: 'top', color: Colors.white, mode: 5),
        const DanmakuItem(time: 1.6, text: 'reverse', color: Colors.white, mode: 6),
      ];

      expect(
        DanmakuView.selectActiveIndices(items, 2.0, windowSec: 8.0),
        [0, 1, 2, 3],
      );

      DanmakuPreferences.instance.resetForTesting(showTop: false, showBottom: false);
      expect(
        DanmakuView.selectActiveIndices(items, 2.0, windowSec: 8.0),
        [0, 3],
      );

      DanmakuPreferences.instance.resetForTesting(showScroll: false, showReverse: false);
      expect(
        DanmakuView.selectActiveIndices(items, 2.0, windowSec: 8.0),
        [1, 2],
      );
    });

    test('buildCacheKey differentiates stroke, gradient and fontFamily', () {
      final base = DanmakuPainterCache.buildCacheKey(
        effectiveColor: Colors.white,
        fontSize: 16.0,
        opacityBucket: 17,
        strokeWidthScale: 1.0,
        textGradient: false,
        fontFamily: '',
        text: 'hello',
      );
      final diffStroke = DanmakuPainterCache.buildCacheKey(
        effectiveColor: Colors.white,
        fontSize: 16.0,
        opacityBucket: 17,
        strokeWidthScale: 1.8,
        textGradient: false,
        fontFamily: '',
        text: 'hello',
      );
      final diffGrad = DanmakuPainterCache.buildCacheKey(
        effectiveColor: Colors.white,
        fontSize: 16.0,
        opacityBucket: 17,
        strokeWidthScale: 1.0,
        textGradient: true,
        fontFamily: '',
        text: 'hello',
      );
      final diffFont = DanmakuPainterCache.buildCacheKey(
        effectiveColor: Colors.white,
        fontSize: 16.0,
        opacityBucket: 17,
        strokeWidthScale: 1.0,
        textGradient: false,
        fontFamily: 'MohaiSerif',
        text: 'hello',
      );

      expect({base, diffStroke, diffGrad, diffFont}.length, 4);
    });

    test('computeDrawX moves mode 6 left-to-right and mode 1 right-to-left', () {
      final normalStart = DanmakuPainterCache.computeDrawX(
        rawMode: 1,
        canvasWidth: 1000,
        textWidth: 100,
        progress: 0.0,
      );
      final normalEnd = DanmakuPainterCache.computeDrawX(
        rawMode: 1,
        canvasWidth: 1000,
        textWidth: 100,
        progress: 1.0,
      );
      expect(normalStart, 1000);
      expect(normalEnd, -100);

      final revStart = DanmakuPainterCache.computeDrawX(
        rawMode: 6,
        canvasWidth: 1000,
        textWidth: 100,
        progress: 0.0,
      );
      final revEnd = DanmakuPainterCache.computeDrawX(
        rawMode: 6,
        canvasWidth: 1000,
        textWidth: 100,
        progress: 1.0,
      );
      expect(revStart, -100);
      expect(revEnd, 1000);

      final centered = DanmakuPainterCache.computeDrawX(
        rawMode: 5,
        canvasWidth: 1000,
        textWidth: 200,
        progress: 0.5,
      );
      expect(centered, 400);
    });
  });

  group('SubtitleTransformBridge & permissions', () {
    test('slot registry and manifest accept player.subtitleOverlay and subtitle.transform', () {
      expect(SlotAndExtensionRegistry.isValidSlotName('player.subtitleOverlay'), isTrue);
      final manifestJson = jsonEncode({
        'schemaVersion': 2,
        'id': 'demo.subtitle-translator',
        'name': '双语字幕插件',
        'version': '1.0.0',
        'entryHtml': 'index.html',
        'slots': [
          {'slot': 'player.subtitleOverlay', 'label': '字幕浮层'},
        ],
        'permissions': ['subtitle.transform'],
      });
      final res = WebBundleManifest.parseAndValidate(manifestJson);
      expect(res.errors, isEmpty);
      expect(res.manifest, isNotNull);
      expect(res.manifest!.permissions, contains('subtitle.transform'));
    });

    test('unpermitted subtitle.* call fails closed', () async {
      final res = await BridgeNamespaceRegistry.instance.tryDispatch(
        'subtitle.getState',
        const {},
        const BridgeNamespaceCallContext(
          providerId: 'untrusted',
          grantedPermissions: [],
        ),
      );
      expect(res, isNotNull);
      expect(res!['ok'], isFalse);
      expect('${res['message']}', contains('subtitle.transform'));
    });

    test('getState redacts media URLs/cookies and submitTranslation sorts/validates/emits', () async {
      SubtitleTransformBridge.instance.updateTrackMetadata(
        trackId: 'trk-1',
        language: 'en',
        format: 'srt',
      );
      SubtitleTransformBridge.instance.updateActiveCue(
        positionMs: 1500,
        cue: const SubtitleOverlayCue(
          id: 'c1',
          startMs: 1000,
          endMs: 3000,
          text: 'Hello world',
          translatedText: '',
        ),
      );

      const ctx = BridgeNamespaceCallContext(
        providerId: 'sub-plugin-1',
        grantedPermissions: ['subtitle.transform'],
      );
      final stateRes = await BridgeNamespaceRegistry.instance.tryDispatch(
        'subtitle.getState',
        const {},
        ctx,
      );
      expect(stateRes!['ok'], isTrue);
      final data = stateRes['data'] as Map<String, dynamic>;
      expect(data['trackId'], 'trk-1');
      expect(data['format'], 'srt');
      expect(data.containsKey('videoUrl'), isFalse);
      expect(data.containsKey('headers'), isFalse);
      expect(data.containsKey('cookie'), isFalse);

      final events = <BridgeEventEnvelope>[];
      final sub = BridgeEventHub.instance.stream.listen((e) {
        if (e.eventName == 'subtitleCueChanged') events.add(e);
      });
      addTearDown(sub.cancel);

      // Unsorted batch + invalid interval (endMs <= startMs) + oversized cue text
      final submitRes = await BridgeNamespaceRegistry.instance.tryDispatch(
        'subtitle.submitTranslation',
        {
          'cues': [
            {'startMs': 5000, 'endMs': 7000, 'text': 'Second', 'translatedText': '第二句'},
            {'startMs': 3000, 'endMs': 2000, 'text': 'Invalid', 'translatedText': '非法'},
            {'startMs': 1000, 'endMs': 3000, 'text': 'Hello', 'translatedText': '你好'},
          ],
        },
        ctx,
      );
      await Future<void>.delayed(Duration.zero);

      expect(submitRes!['ok'], isTrue);
      expect((submitRes['data'] as Map)['accepted'], 2);
      expect(SubtitleTransformBridge.instance.lookupOverlayCue(1500)?.translatedText, '你好');
      expect(SubtitleTransformBridge.instance.lookupOverlayCue(6000)?.translatedText, '第二句');
      expect(SubtitleTransformBridge.instance.lookupOverlayCue(4000), isNull);
      expect(events, isNotEmpty);

      // Batch limit enforcement
      final tooMany = List.generate(
        SubtitleTransformBridge.maxCuesPerBatch + 1,
        (i) => {'startMs': i * 100, 'endMs': i * 100 + 50, 'text': 't$i', 'translatedText': 'x$i'},
      );
      final overflowRes = await BridgeNamespaceRegistry.instance.tryDispatch(
        'subtitle.submitTranslation',
        {'cues': tooMany},
        ctx,
      );
      expect(overflowRes!['ok'], isFalse);

      // Clear resets overrides
      final clearRes = await BridgeNamespaceRegistry.instance.tryDispatch(
        'subtitle.clear',
        const {},
        ctx,
      );
      expect(clearRes!['ok'], isTrue);
      expect(SubtitleTransformBridge.instance.overlayCues, isEmpty);
      expect(SubtitleTransformBridge.instance.lookupOverlayCue(1500), isNull);
    });

    test('submitTranslation/injectTrack generates SRT and injects into native player track callbacks', () async {
      String? injectedPath;
      String? injectedTitle;
      String? injectedContent;
      String? removedTitle;
      String? selectedTrack;
      SubtitleTransformBridge.instance.attachPlayerTrackCallbacks(
        onInjectTrack: ({required filePath, required title, activate = true}) async {
          injectedPath = filePath;
          injectedTitle = title;
          injectedContent = await File(filePath).readAsString();
          return true;
        },
        onRemoveTrack: (title) async {
          removedTitle = title;
        },
        onSelectTrack: (trackId) async {
          selectedTrack = trackId;
          return true;
        },
        onListTracks: () => const [
          {'id': 'trk_en', 'title': '英语', 'language': 'en'},
        ],
        onGetPositionMs: () => 238000,
      );
      const ctx = BridgeNamespaceCallContext(
        providerId: 'demo.bilingual-subtitle',
        grantedPermissions: ['subtitle.transform'],
      );

      final stateRes = await BridgeNamespaceRegistry.instance.tryDispatch('subtitle.getState', const {}, ctx);
      expect((stateRes!['data'] as Map)['positionMs'], 238000);
      expect((stateRes['data'] as Map)['hasSoftSubtitleTrack'], isTrue);

      final res = await BridgeNamespaceRegistry.instance.tryDispatch(
        'subtitle.submitTranslation',
        {
          'title': '演示双语字幕',
          'cues': [
            {'startMs': 1000, 'endMs': 3500, 'text': 'Welcome', 'translatedText': '欢迎使用墨海'},
          ],
        },
        ctx,
      );
      expect(res!['ok'], isTrue);
      expect((res['data'] as Map)['injectedToPlayer'], isTrue);
      expect(injectedTitle, '演示双语字幕');
      expect(injectedContent, contains('00:00:01,000 --> 00:00:03,500'));
      expect(injectedContent, contains('Welcome'));
      expect(injectedContent, contains('欢迎使用墨海'));
      expect(injectedPath, isNotNull);

      final listRes = await BridgeNamespaceRegistry.instance.tryDispatch('subtitle.listTracks', const {}, ctx);
      expect((listRes!['data'] as Map)['tracks'], isNotEmpty);

      final selRes = await BridgeNamespaceRegistry.instance.tryDispatch(
        'subtitle.selectTrack',
        const {'trackId': 'trk_en'},
        ctx,
      );
      expect(selRes!['ok'], isTrue);
      expect(selectedTrack, 'trk_en');

      final rawRes = await BridgeNamespaceRegistry.instance.tryDispatch(
        'subtitle.injectTrack',
        const {'title': '原始VTT', 'format': 'vtt', 'content': 'WEBVTT\n\n00:00:01.000 --> 00:00:02.000\nHi'},
        ctx,
      );
      expect(rawRes!['ok'], isTrue);
      expect(injectedTitle, '原始VTT');
      expect(injectedContent, startsWith('WEBVTT'));

      final clearRes = await BridgeNamespaceRegistry.instance.tryDispatch('subtitle.clear', const {}, ctx);
      expect(clearRes!['ok'], isTrue);
      expect(removedTitle, '原始VTT');
    });

    test('FontAssetRegistry.scanBundlesDirectory restores persisted font bundles', () async {
      FontAssetRegistry.instance.resetForTest();
      final tmp = await Directory.systemTemp.createTemp('mohai_font_scan_');
      addTearDown(() async {
        FontAssetRegistry.instance.resetForTest();
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });
      final bundleDir = Directory('${tmp.path}${Platform.pathSeparator}demo.font');
      await Directory('${bundleDir.path}${Platform.pathSeparator}assets').create(recursive: true);
      await File('${bundleDir.path}${Platform.pathSeparator}assets${Platform.pathSeparator}demo.ttf')
          .writeAsBytes([0, 1, 0, 0]);
      await File('${bundleDir.path}${Platform.pathSeparator}mohai-slot.json').writeAsString(jsonEncode({
        'schemaVersion': 2,
        'kind': 'font',
        'id': 'demo.font',
        'name': '演示字体包',
        'version': '1.0.0',
        'fonts': [
          {'id': 'sans', 'label': '演示无衬线', 'regular': 'assets/demo.ttf'},
        ],
      }));

      final loadedCount = await FontAssetRegistry.instance.scanBundlesDirectory(tmp);
      expect(loadedCount, 1);
      expect(FontAssetRegistry.instance.registeredFonts.map((f) => f.displayName), contains('演示无衬线'));
    });
  });
}
