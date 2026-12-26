import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/kernel/player_slot_bridge.dart';
import 'package:deepcloud_mobile/domain/models/reader_theme.dart';
import 'package:deepcloud_mobile/presentation/pages/reader/reader_slot_bridge_helper.dart';

void main() {
  test('PlayerSlotBridge validates reader config keys', () async {
    final bridge = PlayerSlotBridge.instance;
    bridge.resetForTest();
    final token = bridge.attachHandler(
      (cmd, payload) async => true,
      configApplier: (patch) async => (ok: true, message: 'ok', applied: patch, rejected: const <String>[]),
    );

    final ok = await bridge.configure(
      grantedPermissions: const ['player.configure'],
      patch: {
        'fontSize': 22,
        'readerTheme': 'dark',
        'pageFlipMode': true,
        'readingMode': 'flip',
      },
    );
    expect(ok.ok, isTrue);
    expect(ok.data['rejected'], isEmpty);

    final bad = await bridge.configure(
      grantedPermissions: const ['player.configure'],
      patch: {
        'fontSize': 99,
        'readerTheme': 'neon',
        'pageFlipMode': 'yes',
        'readingMode': 'diagonal',
      },
    );
    expect(bad.ok, isFalse);
    expect(bad.data['rejected'], containsAll(['fontSize', 'readerTheme', 'pageFlipMode', 'readingMode']));

    bridge.detachHandler(token);
    bridge.resetForTest();
  });

  test('Novel and Comic helpers handle commands, capabilities and honest rejections', () async {
    double fontSize = 18;
    ReaderThemeMode themeMode = ReaderThemeMode.parchment;
    bool flip = false;
    bool showControls = true;
    int? chapterPicked;

    final moved = await ReaderSlotBridgeHelper.handleNovelCommand(
      'next',
      const {},
      currentIndex: 1,
      totalChapters: 5,
      onSelectChapter: (i) async => chapterPicked = i,
    );
    expect(moved, isTrue);
    expect(chapterPicked, 2);

    final novelCaps = ReaderSlotBridgeHelper.buildNovelCapabilities(
      fontSize: fontSize,
      themeMode: themeMode,
      pageFlipMode: flip,
      showControls: showControls,
      chapterIndex: 2,
      chapterCount: 5,
    );
    expect(novelCaps['kind'], 'novel');
    expect(novelCaps['availableReaderThemes'], contains('dark'));

    final novelCfg = ReaderSlotBridgeHelper.applyNovelConfig(
      {'fontSize': 24.0, 'readerTheme': 'green', 'pageFlipMode': true, 'overlayHidden': true, 'hwdec': 'no'},
      onFontSize: (s) => fontSize = s,
      onThemeMode: (m) => themeMode = m,
      onPageFlipMode: (f) => flip = f,
      onOverlayHidden: (h) => showControls = !h,
    );
    expect(novelCfg.ok, isTrue);
    expect(fontSize, 24.0);
    expect(themeMode, ReaderThemeMode.green);
    expect(flip, isTrue);
    expect(showControls, isFalse);
    expect(novelCfg.rejected, ['hwdec']);

    String readingMode = 'scroll';
    bool comicControls = true;
    int? jumpedPage;
    final jumped = await ReaderSlotBridgeHelper.handleComicCommand(
      'seek',
      {'pageIndex': 3},
      currentEpisodeIndex: 0,
      totalEpisodes: 4,
      totalPages: 10,
      onSelectEpisode: (_) async {},
      onJumpPage: (p) => jumpedPage = p,
    );
    expect(jumped, isTrue);
    expect(jumpedPage, 3);

    final comicCfg = ReaderSlotBridgeHelper.applyComicConfig(
      {'readingMode': 'flip', 'overlayHidden': true, 'eqPreset': 'vocal'},
      onReadingMode: (m) => readingMode = m,
      onOverlayHidden: (h) => comicControls = !h,
    );
    expect(comicCfg.ok, isTrue);
    expect(readingMode, 'flip');
    expect(comicControls, isFalse);
    expect(comicCfg.rejected, ['eqPreset']);
  });
}
