import '../../../core/kernel/player_slot_bridge.dart';
import '../../../domain/models/reader_theme.dart';

/// 小说与漫画阅读器统一 `PlayerSlotBridge` 协议辅助类
class ReaderSlotBridgeHelper {
  ReaderSlotBridgeHelper._();

  static void publishNovelSnapshot({
    required String title,
    required String chapterTitle,
    required String detailUrl,
    required String ruleTitle,
    required int chapterIndex,
    required int chapterCount,
  }) =>
      PlayerSlotBridge.instance.publishSnapshot(
        PlayerSlotContextSnapshot(
          mediaType: 'novel',
          title: title,
          episodeTitle: chapterTitle,
          detailUrl: detailUrl,
          ruleTitle: ruleTitle,
          positionMs: chapterIndex,
          durationMs: chapterCount,
        ),
        force: true,
      );

  static void publishComicSnapshot({
    required String title,
    required String episodeTitle,
    required String detailUrl,
    required String ruleTitle,
    required int pageIndex,
    required int pageCount,
  }) =>
      PlayerSlotBridge.instance.publishSnapshot(
        PlayerSlotContextSnapshot(
          mediaType: 'comic',
          title: title,
          episodeTitle: episodeTitle,
          detailUrl: detailUrl,
          ruleTitle: ruleTitle,
          positionMs: pageIndex,
          durationMs: pageCount,
        ),
        force: true,
      );

  static int attachNovel({
    required String title,
    required String chapterTitle,
    required String detailUrl,
    required String ruleTitle,
    required int Function() chapterIndex,
    required int totalChapters,
    required double Function() fontSize,
    required ReaderThemeMode Function() themeMode,
    required bool Function() pageFlipMode,
    required bool Function() showControls,
    required Future<void> Function(int index) onSelectChapter,
    required void Function(double size) onFontSize,
    required void Function(ReaderThemeMode mode) onThemeMode,
    required void Function(bool flip) onPageFlipMode,
    required void Function(bool hidden) onOverlayHidden,
  }) {
    PlayerSlotBridge.instance.publishSnapshot(
      PlayerSlotContextSnapshot(
        mediaType: 'novel', title: title, episodeTitle: chapterTitle,
        detailUrl: detailUrl, ruleTitle: ruleTitle,
      ),
      force: true,
    );
    return PlayerSlotBridge.instance.attachHandler(
      (cmd, payload) => handleNovelCommand(
        cmd, payload,
        currentIndex: chapterIndex(), totalChapters: totalChapters, onSelectChapter: onSelectChapter,
      ),
      capabilitiesProvider: () => buildNovelCapabilities(
        fontSize: fontSize(), themeMode: themeMode(), pageFlipMode: pageFlipMode(),
        showControls: showControls(), chapterIndex: chapterIndex(), chapterCount: totalChapters,
      ),
      configApplier: (patch) async => applyNovelConfig(
        patch,
        onFontSize: onFontSize, onThemeMode: onThemeMode,
        onPageFlipMode: onPageFlipMode, onOverlayHidden: onOverlayHidden,
      ),
    );
  }

  static Future<bool> handleNovelCommand(
    String command,
    Map<String, dynamic> payload, {
    required int currentIndex,
    required int totalChapters,
    required Future<void> Function(int index) onSelectChapter,
  }) async {
    if (totalChapters <= 0) return false;
    switch (command) {
      case 'next':
        if (currentIndex + 1 >= totalChapters) return false;
        await onSelectChapter(currentIndex + 1);
        return true;
      case 'previous':
        if (currentIndex <= 0) return false;
        await onSelectChapter(currentIndex - 1);
        return true;
      case 'seek':
        final idx = int.tryParse('${payload['chapterIndex'] ?? payload['index'] ?? payload['positionMs'] ?? ''}');
        if (idx == null || idx < 0 || idx >= totalChapters) return false;
        await onSelectChapter(idx);
        return true;
      default:
        return false;
    }
  }

  static Map<String, dynamic> buildNovelCapabilities({
    required double fontSize,
    required ReaderThemeMode themeMode,
    required bool pageFlipMode,
    required bool showControls,
    required int chapterIndex,
    required int chapterCount,
  }) =>
      {
        'kind': 'novel',
        'fontSize': fontSize,
        'readerTheme': themeMode.name,
        'availableReaderThemes': [for (final m in ReaderThemeMode.values) m.name],
        'pageFlipMode': pageFlipMode,
        'overlayHidden': !showControls,
        'chapterIndex': chapterIndex,
        'chapterCount': chapterCount,
      };

  static ({bool ok, String message, Map<String, dynamic> applied, List<String> rejected})
      applyNovelConfig(
    Map<String, dynamic> patch, {
    required void Function(double size) onFontSize,
    required void Function(ReaderThemeMode mode) onThemeMode,
    required void Function(bool flip) onPageFlipMode,
    required void Function(bool hidden) onOverlayHidden,
  }) {
    final applied = <String, dynamic>{};
    final rejected = <String>[];
    double? parseDouble(dynamic raw) {
      if (raw is num) {
        final d = raw.toDouble();
        return d.isFinite ? d : null;
      }
      if (raw is String) {
        final d = double.tryParse(raw.trim());
        return (d != null && d.isFinite) ? d : null;
      }
      return null;
    }

    for (final entry in patch.entries) {
      final k = entry.key;
      final v = entry.value;
      switch (k) {
        case 'fontSize':
          final size = parseDouble(v);
          if (size == null || size <= 0) {
            rejected.add(k);
            break;
          }
          onFontSize(size);
          applied[k] = size;
        case 'readerTheme':
          final mode = ReaderThemeMode.values.where((m) => m.name == '$v').firstOrNull;
          if (mode == null) {
            rejected.add(k);
          } else {
            onThemeMode(mode);
            applied[k] = mode.name;
          }
        case 'pageFlipMode':
          if (v is! bool) {
            rejected.add(k);
            break;
          }
          onPageFlipMode(v);
          applied[k] = v;
        case 'overlayHidden':
          if (v is! bool) {
            rejected.add(k);
            break;
          }
          onOverlayHidden(v);
          applied[k] = v;
        default:
          rejected.add(k);
      }
    }
    return (
      ok: applied.isNotEmpty,
      message: applied.isNotEmpty ? 'ok' : '没有可应用的小说阅读器配置项',
      applied: applied,
      rejected: rejected,
    );
  }

  static Future<bool> handleComicCommand(
    String command,
    Map<String, dynamic> payload, {
    required int currentEpisodeIndex,
    required int totalEpisodes,
    required int totalPages,
    required Future<void> Function(int index) onSelectEpisode,
    required void Function(int pageIndex) onJumpPage,
  }) async {
    switch (command) {
      case 'next':
        if (totalEpisodes <= 0 || currentEpisodeIndex + 1 >= totalEpisodes) return false;
        await onSelectEpisode(currentEpisodeIndex + 1);
        return true;
      case 'previous':
        if (totalEpisodes <= 0 || currentEpisodeIndex <= 0) return false;
        await onSelectEpisode(currentEpisodeIndex - 1);
        return true;
      case 'seek':
        final pageIdx = int.tryParse('${payload['pageIndex'] ?? payload['index'] ?? payload['positionMs'] ?? ''}');
        if (pageIdx == null || totalPages <= 0 || pageIdx < 0 || pageIdx >= totalPages) return false;
        onJumpPage(pageIdx);
        return true;
      default:
        return false;
    }
  }

  static Map<String, dynamic> buildComicCapabilities({
    required String readingMode,
    required bool showControls,
    required int episodeIndex,
    required int episodeCount,
    required int pageIndex,
    required int pageCount,
  }) =>
      {
        'kind': 'comic',
        'readingMode': readingMode,
        'availableReadingModes': const ['scroll', 'flip'],
        'overlayHidden': !showControls,
        'episodeIndex': episodeIndex,
        'episodeCount': episodeCount,
        'pageIndex': pageIndex,
        'pageCount': pageCount,
      };

  static ({bool ok, String message, Map<String, dynamic> applied, List<String> rejected})
      applyComicConfig(
    Map<String, dynamic> patch, {
    required void Function(String mode) onReadingMode,
    required void Function(bool hidden) onOverlayHidden,
  }) {
    final applied = <String, dynamic>{};
    final rejected = <String>[];
    for (final entry in patch.entries) {
      final k = entry.key;
      final v = entry.value;
      switch (k) {
        case 'readingMode':
          final mode = '$v'.trim();
          if (mode != 'scroll' && mode != 'flip') {
            rejected.add(k);
          } else {
            onReadingMode(mode);
            applied[k] = mode;
          }
        case 'overlayHidden':
          if (v is! bool) {
            rejected.add(k);
            break;
          }
          onOverlayHidden(v);
          applied[k] = v;
        default:
          rejected.add(k);
      }
    }
    return (
      ok: applied.isNotEmpty,
      message: applied.isNotEmpty ? 'ok' : '没有可应用的漫画阅读器配置项',
      applied: applied,
      rejected: rejected,
    );
  }
}
