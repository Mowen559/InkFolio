import 'package:flutter/services.dart';

/// 跨品牌 TV 遥控器与桌面键盘统一按键映射器
///
/// 兼容 Android TV、蓝牙遥控器、飞鼠及桌面键盘在返回键（`goBack`/`browserBack`/`escape`）、
/// 确认键（`select`/`enter`/`gameButtonA`）、频道上下键切集等按键码差异。
class TvRemoteKeyMapper {
  TvRemoteKeyMapper._();

  static bool isSelectKey(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.select ||
      key == LogicalKeyboardKey.enter ||
      key == LogicalKeyboardKey.numpadEnter ||
      key == LogicalKeyboardKey.space ||
      key == LogicalKeyboardKey.gameButtonA;

  // Space must remain literal text while editing with a physical keyboard.
  static bool isInputActivationKey(LogicalKeyboardKey key) => key != LogicalKeyboardKey.space && isSelectKey(key);

  static bool isPlayPauseTrigger(LogicalKeyboardKey key) =>
      isSelectKey(key) || key == LogicalKeyboardKey.keyK || key == LogicalKeyboardKey.mediaPlayPause;

  static bool isBackKey(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.goBack || key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.browserBack;

  static bool isMenuKey(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.contextMenu || key == LogicalKeyboardKey.info || key == LogicalKeyboardKey.f1;

  static bool isPreviousEpisodeKey(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.bracketLeft ||
      key == LogicalKeyboardKey.mediaTrackPrevious ||
      key == LogicalKeyboardKey.channelUp;

  static bool isNextEpisodeKey(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.bracketRight ||
      key == LogicalKeyboardKey.mediaTrackNext ||
      key == LogicalKeyboardKey.channelDown;
}
