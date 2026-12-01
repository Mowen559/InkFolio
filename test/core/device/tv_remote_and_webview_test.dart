import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/tv_remote_key_mapper.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focusable_card.dart';
import 'package:deepcloud_mobile/presentation/components/webview/embedded_webview_chrome.dart';

void main() {
  test('TvRemoteKeyMapper maps Android TV, Bluetooth remote, and keyboard keys uniformly', () {
    expect(TvRemoteKeyMapper.isSelectKey(LogicalKeyboardKey.select), isTrue);
    expect(TvRemoteKeyMapper.isSelectKey(LogicalKeyboardKey.gameButtonA), isTrue);
    expect(TvRemoteKeyMapper.isBackKey(LogicalKeyboardKey.goBack), isTrue);
    expect(TvRemoteKeyMapper.isBackKey(LogicalKeyboardKey.browserBack), isTrue);
    expect(TvRemoteKeyMapper.isBackKey(LogicalKeyboardKey.escape), isTrue);
    expect(TvRemoteKeyMapper.isMenuKey(LogicalKeyboardKey.contextMenu), isTrue);
    expect(TvRemoteKeyMapper.isMenuKey(LogicalKeyboardKey.info), isTrue);
    expect(TvRemoteKeyMapper.isPreviousEpisodeKey(LogicalKeyboardKey.channelUp), isTrue);
    expect(TvRemoteKeyMapper.isNextEpisodeKey(LogicalKeyboardKey.channelDown), isTrue);
  });

  testWidgets('WebView error overlay and media capsule expose TvFocusable controls for remote navigation', (tester) async {
    var retried = false;
    var played = '';

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              EmbeddedWebviewErrorOverlay(
                errorMessage: 'ERR_CONNECTION_TIMED_OUT',
                failedUrl: 'https://example.com/play',
                onRetry: () => retried = true,
              ),
              EmbeddedWebviewMediaCapsule(
                streams: const ['https://cdn.example.com/v.m3u8'],
                onPlayStream: (u) => played = u,
                onDismiss: () {},
              ),
            ],
          ),
        ),
      ),
    );

    expect(find.byType(TvFocusable), findsWidgets);
    await tester.tap(find.text('重新加载'));
    expect(retried, isTrue);

    await tester.tap(find.text('立即起播'));
    expect(played, 'https://cdn.example.com/v.m3u8');
  });
}
